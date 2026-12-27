module Dataline.Worker.Main

open Fable.Core
open Fable.Core.JsInterop
open Dataline.Worker.Platform
open Dataline.Worker.Core
open Dataline.Worker.Core.Json
open Dataline.Worker.Core.Routing

let private smallBody = 4096
let private retryCron = "*/5 * * * *"

let private sharedHeaders =
    [ "x-content-type-options", "nosniff"
      "x-robots-tag", "noindex"
      "strict-transport-security", "max-age=31536000" ]

let private baseHeaders = ("cache-control", "no-store") :: sharedHeaders

let private pageHeaders (nonce: string) (scripts: string) =
    [ "content-type", "text/html; charset=utf-8"
      "content-security-policy",
      $"default-src 'none'; style-src 'nonce-{nonce}';{scripts} img-src data:; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"
      "referrer-policy", "same-origin"
      "cache-control", "no-store, no-transform" ]
    @ sharedHeaders

let private page (status: int) (render: string -> string) =
    let nonce = randomToken 16
    respond status (pageHeaders nonce "") (Some(render nonce))

let private scriptedPage (status: int) (render: string -> string) =
    let nonce = randomToken 16
    respond status (pageHeaders nonce $" script-src 'nonce-{nonce}';") (Some(render nonce))

let private messagePage (status: int) (title: string) (detail: string) =
    page status (fun nonce -> LinkPages.message nonce title detail)

let private jsonReply (status: int) (body: Json) =
    respond status (("content-type", "application/json; charset=utf-8") :: baseHeaders) (Some(serialize body))

let private problem (status: int) (code: string) (message: string) =
    jsonReply status (JObject [ "error", JObject [ "code", JString code; "message", JString message ] ])

let private empty (status: int) = respond status baseHeaders None

let private tooLarge () = problem 413 "TOO_LARGE" "The body is too large."
let private unauthorized () = problem 401 "UNAUTHORIZED" "The token is missing or no longer valid."
let private unknownLink () = problem 404 "UNKNOWN_LINK" "This join link doesn't work."

let private later (env: Env) (context: Context) operation (work: Async<unit>) =
    async {
        try
            do! work
        with failure ->
            Outbound.reportAlertWork env context (ErrorTracking.Background operation) $"Background {operation} failed"
            raise failure
    }
    |> Async.StartAsPromise
    |> context.waitUntil

let private bodyWithin (limit: int) (request: Request) (handle: string -> Async<Response>) =
    async {
        match! readText limit request with
        | Some body -> return! handle body
        | None -> return tooLarge ()
    }

let private stringField (name: string) (body: string) =
    match Json.parse body |> Option.map (field name) with
    | Some(JString value) -> Some value
    | _ -> None

let private redeem (env: Env) (request: Request) =
    bodyWithin smallBody request (fun body ->
        async {
            match stringField "code" body with
            | None -> return problem 400 "INVALID_BODY" "Send a code."
            | Some code when not (isCode code) -> return unknownLink ()
            | Some code ->
                let token = randomToken 32
                let! codeHash = sha256 code |> Async.AwaitPromise
                let! tokenHash = sha256 token |> Async.AwaitPromise
                let! linked = Store.redeemLink env.db codeHash (newId ()) tokenHash (nowSeconds ())

                if linked then
                    return
                        jsonReply
                            200
                            (JObject [ "token", JString token; "sharingWith", JString(defaultArg env.sharingWith "") ])
                else
                    return unknownLink ()
        })

let private deviceOf (env: Env) (request: Request) =
    async {
        match request.headers.get "authorization" with
        | Some header when header.StartsWith "Bearer " ->
            let! hash = sha256 (header.Substring 7) |> Async.AwaitPromise
            return! Store.deviceFor env.db hash
        | _ -> return None
    }

let private putCall (env: Env) (context: Context) (request: Request) (deviceId: string) (callId: string) =
    bodyWithin Report.maxBytes request (fun body ->
        async {
            match Report.parse body with
            | Error path -> return problem 400 "INVALID_REPORT" $"{path} is missing or not valid."
            | Ok report ->
                match! Store.saveCall env.db deviceId callId report (nowSeconds ()) with
                | Store.NotTheirs -> return problem 404 "NOT_FOUND" "Not found."
                | Store.Stored owed ->
                    if owed then
                        later env context "alert_raise" (Outbound.raiseAlert env context callId)

                    return empty 204
        })

let private checkIn (env: Env) (request: Request) (deviceId: string) =
    bodyWithin smallBody request (fun body ->
        async {
            match stringField "appVersion" body with
            | Some version when version.Length <= 64 ->
                do! Store.checkIn env.db deviceId version (nowSeconds ())
                return empty 204
            | _ -> return problem 400 "INVALID_BODY" "Send an appVersion."
        })

let private allowNativeError =
    let counts = System.Collections.Generic.Dictionary<string, int>()
    let mutable resetAt = 0.0
    fun deviceId ->
        let now = nowSeconds ()
        if now >= resetAt then
            counts.Clear()
            resetAt <- now + 60.0

        match counts.TryGetValue deviceId with
        | true, count when count >= 3 -> false
        | false, _ when counts.Count >= 256 -> false
        | _, count ->
            counts.[deviceId] <- count + 1
            true

let private nativeError env context request deviceId =
    bodyWithin 256 request (fun body ->
        async {
            match ErrorTracking.parseNativeError body with
            | None -> return problem 400 "INVALID_BODY" "Invalid error report."
            | Some _ when not (allowNativeError deviceId) -> return empty 429
            | Some error ->
                Outbound.reportNative env context error
                return empty 204
        })

let private deviceCommand (env: Env) (context: Context) (request: Request) (command: DeviceCommand) =
    async {
        match! deviceOf env request with
        | None -> return unauthorized ()
        | Some deviceId ->
            match command with
            | EndSharing ->
                do! Store.revoke env.db deviceId (nowSeconds ())
                return empty 204
            | PutCall callId -> return! putCall env context request deviceId callId
            | CheckIn -> return! checkIn env request deviceId
            | NativeError -> return! nativeError env context request deviceId
    }

let private managePage (env: Env) (status: int) (created: LinkPages.NewLink option) (problem: string option) =
    async {
        let! devices = Store.devices env.db
        return page status (fun nonce -> LinkPages.manage nonce (nowSeconds ()) created problem devices)
    }

let private reportUnreadable (env: Env) (context: Context) (request: Request) (route: string) (detail: string) =
    let failure = exn $"a stored report can't be read: {detail}"
    Outbound.report env context (ErrorTracking.Request(request.method, route)) failure

let private ownerPage (env: Env) (context: Context) (request: Request) (target: OwnerPage) =
    async {
        match target with
        | Overview ->
            let! devices, unreadable = Store.overview env.db

            match unreadable with
            | [] -> ()
            | path :: _ ->
                reportUnreadable env context request "/" $"{unreadable.Length} of them, the first at {path}"

            return page 200 (fun nonce -> OverviewPage.render nonce clock (nowSeconds ()) devices)
        | Devices -> return! managePage env 200 None None
        | CallPage callId ->
            match! Store.call env.db callId with
            | None -> return messagePage 404 "No such report" "It may have been deleted."
            | Some found ->
                let response =
                    match found with
                    | Ok view -> page 200 (fun nonce -> ReportPage.render nonce clock view)
                    | Error path ->
                        reportUnreadable env context request "/calls/:id" path

                        messagePage
                            200
                            "This report can't be read"
                            "dataline kept it, but it's damaged, so there's nothing to show."

                if request.method = "GET" then
                    let! toClear = Store.requestClear env.db callId

                    if toClear then
                        later env context "alert_clear" (Outbound.clearRequested env context callId)

                return response
    }

let private clearBestEffort (env: Env) (context: Context) (callIds: string list) =
    async {
        for callId in callIds do
            do! Outbound.clearAlert env context (Alerts.Call callId) |> Async.Ignore
    }

let private ownerAction (env: Env) (context: Context) (request: Request) (action: OwnerAction) =
    bodyWithin smallBody request (fun body ->
        async {
            let now = nowSeconds ()
            let toDevices () = respond 303 (("location", "/links") :: baseHeaders) None

            match action with
            | CreateLink ->
                let name = (defaultArg (formValue body "name") "").Trim()

                if name = "" || name.Length > LinkPages.maxNameLength then
                    return!
                        managePage env 400 None (Some $"Enter a name of up to {LinkPages.maxNameLength} characters.")
                else
                    let code = randomToken 16
                    let! codeHash = sha256 code |> Async.AwaitPromise
                    let expiresAt = now + LinkPages.linkLifetime
                    do! Store.createLink env.db codeHash name expiresAt

                    let link: LinkPages.NewLink =
                        { Name = name
                          Url = defaultArg env.publicOrigin "" + "/join/" + code
                          ExpiresAt = expiresAt }

                    return! managePage env 200 (Some link) None
            | RevokeDevice ->
                do! Store.revoke env.db (defaultArg (formValue body "device") "") now
                return toDevices ()
            | DeleteDevice ->
                let deviceId = defaultArg (formValue body "device") ""
                let! openAlerts = Store.openAlertsOf env.db deviceId
                do! Store.deleteDevice env.db deviceId
                later env context "alert_clear" (clearBestEffort env context openAlerts)
                return toDevices ()
        })

let private join (env: Env) (code: string) =
    async {
        let! isOpen =
            async {
                if not (isCode code) then
                    return false
                else
                    let! hash = sha256 code |> Async.AwaitPromise
                    return! Store.linkIsOpen env.db hash (nowSeconds ())
            }

        let who = defaultArg env.sharingWith ""

        if isOpen then
            let invitation: SetupPage.Invitation =
                { SharingWith = who
                  Code = code
                  PageUrl = defaultArg env.publicOrigin "" + "/join/" + code
                  CanDownload = SetupPage.offersDownload env.downloadUrl }

            return scriptedPage 200 (fun nonce -> SetupPage.render nonce invitation)
        else
            return page 404 (fun nonce -> SetupPage.closed nonce who)
    }

let private forbidden () =
    messagePage 403 "Not allowed" "This page needs a sign-in."

let private sameOrigin (env: Env) (request: Request) =
    match env.publicOrigin, request.headers.get "origin" with
    | Some expected, Some actual -> expected <> "" && actual = expected
    | _ -> false

let private handle (env: Env) (context: Context) (request: Request) (route: Route) =
    async {
        match route with
        | Health ->
            let version =
                env.versionMetadata
                |> Option.map (fun metadata -> "version", JString metadata.id)
                |> Option.toList

            return jsonReply 200 (JObject(("ok", JBool true) :: version))
        | Owner target ->
            let! allowed = Access.allows env request

            if allowed then return! ownerPage env context request target
            else return forbidden ()
        | OwnerDoes action ->
            let! allowed = Access.allows env request

            if not allowed then return forbidden ()
            elif not (sameOrigin env request) then
                return messagePage 403 "Not allowed" "This request came from another site."
            else return! ownerAction env context request action
        | Join code -> return! join env code
        | RedeemLink -> return! redeem env request
        | Device command -> return! deviceCommand env context request command
        | MethodNotAllowed allowed -> return respond 405 (("allow", allowed) :: baseHeaders) None
        | NotFound -> return messagePage 404 "Not found" "There is nothing here."
    }

let fetch (request: Request) (env: Env) (context: Context) : JS.Promise<Response> =
    let route = Routing.route request.method (pathname request.url)

    async {
        try
            return! handle env context request route
        with
        | _ when route = Device NativeError -> return empty 503
        | failure ->
            Outbound.report env context (ErrorTracking.Request(request.method, template route)) failure

            match route with
            | Join _ ->
                return page 500 (fun nonce -> SetupPage.unavailable nonce (defaultArg env.sharingWith ""))
            | _ -> return problem 500 "INTERNAL" "Internal Server Error"
    }
    |> Async.StartAsPromise

let private retryAlerts (env: Env) (context: Context) =
    async {
        let! owed = Store.owedAlerts env.db

        for callId in owed do
            do! Outbound.raiseAlert env context callId

        let! clears = Store.pendingClears env.db

        for callId in clears do
            do! Outbound.clearRequested env context callId
    }

let private upkeep (env: Env) (context: Context) =
    async {
        let now = nowSeconds ()
        let! openAlerts = Store.expiredOpenAlerts env.db now
        do! clearBestEffort env context openAlerts
        do! Store.deleteExpired env.db now
        let! contacts = Store.contacts env.db
        do! Outbound.reconcileQuietMacs env context (Array.exists (Contact.isQuiet now) contacts)
        do! Outbound.heartbeat env context
    }

let scheduled (controller: obj) (env: Env) (context: Context) : JS.Promise<unit> =
    let expression: string = controller?cron

    async {
        try
            if expression = retryCron then
                do! retryAlerts env context
            else
                do! upkeep env context
        with failure ->
            let message = if expression = retryCron then "Alert retry failed" else "Daily upkeep failed"
            Outbound.reportAlertWork env context (ErrorTracking.Scheduled expression) message
            raise failure
    }
    |> Async.StartAsPromise

exportDefault (createObj [ "fetch" ==> fetch; "scheduled" ==> scheduled ])
