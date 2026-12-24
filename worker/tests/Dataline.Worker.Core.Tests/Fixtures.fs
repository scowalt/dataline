module Dataline.Worker.Core.Tests.Fixtures

open System
open Dataline.Worker.Core
open Dataline.Worker.Core.Report

let at (stamp: string) = (Time.parse stamp).Value

let clock: Time.Clock =
    fun zone instant ->
        try
            let found = TimeZoneInfo.FindSystemTimeZoneById zone
            let local = TimeZoneInfo.ConvertTimeFromUtc(DateTime.UnixEpoch.AddSeconds instant, found)

            Some
                { Year = local.Year
                  Month = local.Month
                  Day = local.Day
                  Hour = local.Hour
                  Minute = local.Minute
                  Second = local.Second }
        with :? TimeZoneNotFoundException ->
            None

let stat leg median loss : LegStat =
    { Leg = leg
      MedianMs = median
      LossPercent = loss }

let incident (culprit: Culprit) : Incident =
    { StartedAt = at "2026-12-29T19:14:08Z"
      EndedAt = Some(at "2026-12-29T19:15:41Z")
      Severity = Outage
      Culprit = culprit
      Link = None
      LinkLost = None
      During =
        Some
            { WifiSignalDBm = Some -52.0
              Legs =
                [ stat RouterLeg (Some 4.0) (Some 0.0)
                  stat HomeBoxLeg (Some 6.0) (Some 0.0)
                  stat IspEdgeLeg None (Some 100.0)
                  stat InternetLeg None (Some 100.0) ] }
      After = None
      Series = []
      Traces = [] }

let setup leg healthy : LegSetup =
    { Leg = leg
      Address = None
      AnsweredWhenHealthy = healthy }

let call (incidents: Incident list) : CallReport =
    { App = "zoom"
      AppVersion = "0.2.0"
      StartedAt = at "2026-12-29T19:00:00Z"
      EndedAt = Some(at "2026-12-29T19:47:00Z")
      TimeZone = "America/New_York"
      Connection = Wifi
      Vpn = false
      Provider = Some { Name = Some "Example ISP"; Asn = Some 64500.0 }
      Legs = [ setup RouterLeg true; setup HomeBoxLeg true; setup IspEdgeLeg true; setup InternetLeg true ]
      Incidents = incidents }

let contractBody =
    """{
  "schemaVersion": 1, "app": "zoom", "appVersion": "0.2.0",
  "startedAt": "2026-12-29T19:00:00Z", "endedAt": "2026-12-29T19:47:00Z",
  "timeZone": "America/New_York", "link": "wifi", "vpn": false,
  "provider": { "name": "Example ISP", "asn": 64500 },
  "legs": [
    { "leg": "router", "address": "192.168.1.1", "answeredWhenHealthy": true },
    { "leg": "homeBox", "address": "192.168.100.1", "answeredWhenHealthy": true },
    { "leg": "ispEdge", "address": "198.51.100.1", "answeredWhenHealthy": true },
    { "leg": "internet", "address": null, "answeredWhenHealthy": true }
  ],
  "incidents": [
    {
      "startedAt": "2026-12-29T19:14:08Z", "endedAt": "2026-12-29T19:15:41Z", "kind": "outage",
      "culprit": { "kind": "modemOrLine", "homeBoxAnswered": true, "reason": null },
      "linkLost": false,
      "during": { "wifiSignalDBm": -52, "legs": [{ "leg": "router", "medianMs": 4, "lossPercent": 0 }] },
      "after": { "wifiSignalDBm": -52, "legs": [] },
      "series": [[-30, -52, 4, 6, 11, 18]],
      "traces": [{ "at": "2026-12-29T19:14:20Z", "hops": [{ "ttl": 1, "address": "192.168.1.1", "ms": 4 }] }]
    }
  ]
}"""
