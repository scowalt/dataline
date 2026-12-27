module Dataline.Worker.Outbound

open Fable.Core
open Dataline.Worker.Platform
open Dataline.Worker.Core

let private present (value: string option) =
    value |> Option.filter (fun text -> text <> "")

let private alerts (env: Env) =
    match present env.alertsUrl, present env.alertsToken with
    | Some url, Some token -> Some(url, [ "authorization", "Bearer " + token; "content-type", "application/json" ])
    | _ ->
        log "alerts_not_configured"
        None

let private deliver event url headers body =
    async {
        try
            let! response = send "POST" url headers body

            if response.ok then
                return Ok()
            else
                log $"{event}_rejected_{response.status}"
                return Error $"HTTP {response.status}"
        with _ ->
            log $"{event}_unreachable"
            return Error "unreachable"
    }

let private capture (env: Env) (context: Context) origin failure =
    try
        match ErrorTracking.destination env.errorTrackingHost env.errorTrackingKey with
        | None -> ()
        | Some destination ->
            let release = env.versionMetadata |> Option.map (fun metadata -> metadata.id)
            let body = ErrorTracking.body destination (isoNow ()) release origin failure

            deliver "error_tracking" destination.Endpoint [ "content-type", "application/json" ] (Some body)
            |> Async.Ignore
            |> Async.StartAsPromise
            |> context.waitUntil
    with _ ->
        log "error_tracking_unavailable"

let reportNative (env: Env) (context: Context) error =
    match ErrorTracking.destination env.errorTrackingHost env.errorTrackingKey with
    | None -> ()
    | Some destination ->
        async {
            try
                let body = ErrorTracking.nativeBody destination (isoNow ()) error
                do! sendDirect "POST" destination.Endpoint [ "content-type", "application/json" ] (Some body) |> Async.Ignore
            with _ -> ()
        }
        |> Async.StartAsPromise
        |> context.waitUntil

let report (env: Env) (context: Context) (origin: ErrorTracking.Origin) (failure: exn) =
    let failed: ErrorTracking.Failure =
        { Name = errorName failure
          Message = errorMessage failure
          Stack = errorStack failure }

    log $"unhandled_error: {ErrorTracking.scrub failed.Name}: {ErrorTracking.scrub failed.Message}"
    capture env context origin failed

let reportAlertWork env context origin message =
    log $"unhandled_error: AlertWorkError: {message}"
    capture env context origin { Name = "AlertWorkError"; Message = message; Stack = None }

let private post (env: Env) (context: Context) (event: string) (url: string -> string) (body: string option) =
    async {
        match alerts env with
        | None -> return false
        | Some(alertsUrl, headers) ->
            match! deliver event (url alertsUrl) headers body with
            | Ok() -> return true
            | Error reason ->
                capture env context (ErrorTracking.Router event)
                    { Name = "AlertSendError"
                      Message = $"{event}: {reason}"
                      Stack = None }
                return false
    }

let private sendAlert (env: Env) (context: Context) (alert: Alerts.Alert) =
    let body = Alerts.raiseBody (defaultArg env.publicOrigin "") alert
    post env context "alert_raise" Alerts.raiseUrl (Some body)

let clearAlert (env: Env) (context: Context) (alert: Alerts.Alert) =
    post env context "alert_clear" Alerts.clearUrl (Some(Alerts.clearBody alert))

let reconcileQuietMacs (env: Env) (context: Context) (anyQuiet: bool) =
    let reconcile = if anyQuiet then sendAlert else clearAlert
    reconcile env context Alerts.QuietMacs |> Async.Ignore

let clearRequested (env: Env) (context: Context) (callId: string) =
    async {
        let! cleared = clearAlert env context (Alerts.Call callId)

        if cleared then
            do! Store.alertCleared env.db callId
    }

let raiseAlert (env: Env) (context: Context) (callId: string) =
    async {
        let! claimed = Store.claimAlert env.db callId (nowSeconds ())

        if claimed then
            let! sent = sendAlert env context (Alerts.Call callId)

            if not sent then
                do! Store.releaseAlert env.db callId
            else
                let! recorded = Store.alertSent env.db callId

                if not recorded then
                    do! Store.clearAgain env.db callId
                    do! clearRequested env context callId
    }

let heartbeat (env: Env) (context: Context) =
    post env context "heartbeat" Alerts.heartbeatUrl None |> Async.Ignore
