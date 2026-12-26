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

let private delivered (event: string) (request: Async<Response>) =
    async {
        match! Async.Catch request with
        | Choice1Of2 response when response.ok -> return true
        | Choice1Of2 response ->
            log $"{event}_rejected_{response.status}"
            return false
        | Choice2Of2 _ ->
            log $"{event}_unreachable"
            return false
    }

let private post (env: Env) (event: string) (url: string -> string) (body: string option) =
    async {
        match alerts env with
        | None -> return false
        | Some(alertsUrl, headers) -> return! delivered event (send "POST" (url alertsUrl) headers body)
    }

let private sendAlert (env: Env) (alert: Alerts.Alert) =
    let body = Alerts.raiseBody (defaultArg env.publicOrigin "") alert
    post env "alert_raise" Alerts.raiseUrl (Some body)

let clearAlert (env: Env) (alert: Alerts.Alert) =
    post env "alert_clear" Alerts.clearUrl (Some(Alerts.clearBody alert))

let reconcileQuietMacs (env: Env) (anyQuiet: bool) =
    let reconcile = if anyQuiet then sendAlert else clearAlert
    reconcile env Alerts.QuietMacs |> Async.Ignore

let clearRequested (env: Env) (callId: string) =
    async {
        let! cleared = clearAlert env (Alerts.Call callId)

        if cleared then
            do! Store.alertCleared env.db callId
    }

let raiseAlert (env: Env) (callId: string) =
    async {
        let! claimed = Store.claimAlert env.db callId (nowSeconds ())

        if claimed then
            let! sent = sendAlert env (Alerts.Call callId)

            if not sent then
                do! Store.releaseAlert env.db callId
            else
                let! recorded = Store.alertSent env.db callId

                if not recorded then
                    do! Store.clearAgain env.db callId
                    do! clearRequested env callId
    }

let heartbeat (env: Env) =
    post env "heartbeat" Alerts.heartbeatUrl None |> Async.Ignore

let report (env: Env) (context: Context) (origin: ErrorTracking.Origin) (failure: exn) =
    let failed: ErrorTracking.Failure =
        { Name = errorName failure
          Message = errorMessage failure
          Stack = errorStack failure }

    log $"unhandled_error: {ErrorTracking.scrub failed.Name}: {ErrorTracking.scrub failed.Message}"

    match ErrorTracking.destination env.errorTrackingHost env.errorTrackingKey with
    | None -> ()
    | Some destination ->
        let release = env.versionMetadata |> Option.map (fun metadata -> metadata.id)
        let body = ErrorTracking.body destination (isoNow ()) release origin failed

        send "POST" destination.Endpoint [ "content-type", "application/json" ] (Some body)
        |> delivered "error_tracking"
        |> Async.Ignore
        |> Async.StartAsPromise
        |> context.waitUntil
