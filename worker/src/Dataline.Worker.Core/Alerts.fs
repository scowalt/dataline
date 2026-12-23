module Dataline.Worker.Core.Alerts

open Dataline.Worker.Core.Json

let source = "dataline"
let title = "A shared call had connection trouble"
let action = "Open the report for the likely cause and next steps"

let key (callId: string) = $"call:{callId}"

let raiseBody (publicOrigin: string) (callId: string) =
    JObject
        [ "key", JString(key callId)
          "sev", JString "P2"
          "title", JString title
          "action", JString action
          "url", JString $"{publicOrigin}/calls/{callId}" ]
    |> serialize

let clearBody (callId: string) =
    JObject [ "key", JString(key callId) ] |> serialize

let raiseUrl (alertsUrl: string) = $"{alertsUrl.TrimEnd '/'}/alert"
let clearUrl (alertsUrl: string) = $"{alertsUrl.TrimEnd '/'}/clear"

let heartbeatUrl (alertsUrl: string) =
    $"{alertsUrl.TrimEnd '/'}/heartbeat/{source}/upkeep?every=1d"
