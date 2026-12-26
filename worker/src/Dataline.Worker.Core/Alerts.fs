module Dataline.Worker.Core.Alerts

open Dataline.Worker.Core.Json

let source = "dataline"

type Alert =
    | Call of callId: string
    | QuietMacs

let private key = function
    | Call callId -> $"call:{callId}"
    | QuietMacs -> "dataline:quiet-macs"

let raiseBody (publicOrigin: string) (alert: Alert) =
    let title, action, url =
        match alert with
        | Call callId ->
            "A shared call had connection trouble",
            "Open the report for the likely cause and next steps",
            $"{publicOrigin}/calls/{callId}"
        | QuietMacs ->
            $"No contact from a linked Mac for over {Contact.quietDays} days",
            $"Check the call reports overview. {Contact.explanation}",
            $"{publicOrigin}/"

    JObject
        [ "key", JString(key alert)
          "sev", JString "P2"
          "title", JString title
          "action", JString action
          "url", JString url ]
    |> serialize

let clearBody (alert: Alert) =
    JObject [ "key", JString(key alert) ] |> serialize

let raiseUrl (alertsUrl: string) = $"{alertsUrl.TrimEnd '/'}/alert"
let clearUrl (alertsUrl: string) = $"{alertsUrl.TrimEnd '/'}/clear"

let heartbeatUrl (alertsUrl: string) =
    $"{alertsUrl.TrimEnd '/'}/heartbeat/{source}/upkeep?every=1d"
