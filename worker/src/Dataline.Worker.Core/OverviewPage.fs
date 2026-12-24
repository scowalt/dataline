module Dataline.Worker.Core.OverviewPage

open Dataline.Worker.Core.Html
open Dataline.Worker.Core.Layout
open Dataline.Worker.Core.Meaning
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Time
open Dataline.Worker.Core.Wording

type DeviceCall = { Id: string; Report: CallReport }

type DeviceView =
    { Name: string
      LinkedAt: Instant
      RevokedAt: Instant option
      CheckedInAt: Instant option
      Calls: DeviceCall list }

let private quietAfter = 3.0 * 86400.0
let private shownCalls = 12

let private dropsOf (clock: Clock) (calls: DeviceCall list) : Pattern.Drop list =
    calls
    |> List.collect (fun call ->
        let zone = zoned clock call.Report.TimeZone call.Report.StartedAt

        [ for incident in call.Report.Incidents ->
              { At = incident.StartedAt
                Meaning = meaningOf call.Report.Connection incident
                Link = linkOf call.Report.Connection incident
                Day = monthDay (zone.At incident.StartedAt) } ])

let private lastSeen (now: Instant) (device: DeviceView) =
    match device.RevokedAt, device.CheckedInAt with
    | Some revoked, _ -> $"Sharing ended {ago now revoked}."
    | None, None -> "dataline hasn't checked in yet."
    | None, Some checkedIn when now - checkedIn > quietAfter ->
        $"dataline last checked in {ago now checkedIn}. It may not be running."
    | None, Some checkedIn -> $"dataline last checked in {ago now checkedIn}."

let private tallyChart (counts: Pattern.Tally) =
    let most = counts |> List.map snd |> List.max |> max 1

    el
        "div"
        [ cls "tally" ]
        [ for blame, drops in counts do
              let width, shade =
                  if drops = 0 then "0.7", "zero"
                  else string (100.0 * float drops / float most), "fill"

              yield el "span" [] [ text (label blame) ]

              yield
                  el
                      "svg"
                      [ cls "bar"; "viewBox", "0 0 100 16"; "preserveAspectRatio", "none"; "aria-hidden", "true" ]
                      [ el "rect" [ "x", "0"; "y", "0"; "width", width; "height", "16"; cls shade ] [] ]

              yield el "span" [ cls "n" ] [ text (string drops) ] ]

let private lane (report: CallReport) =
    let start = report.StartedAt

    let finish =
        match report.EndedAt with
        | Some ended -> ended
        | None ->
            report.Incidents
            |> List.map (fun incident -> defaultArg incident.EndedAt incident.StartedAt)
            |> List.fold max (start + 60.0)

    let total = max 1.0 (finish - start)
    let scale (seconds: float) = 1000.0 * (max 0.0 (min seconds total)) / total

    let marks =
        [ for incident in report.Incidents ->
              let left = min 992.0 (scale (incident.StartedAt - start))
              let ended = defaultArg incident.EndedAt finish
              let width = max 8.0 (min (1000.0 - left) (scale (ended - start) - left))
              let shade = match incident.Severity with
                          | Outage -> "out"
                          | Degraded -> "slow"

              el "rect" [ "x", string left; "y", "0"; "width", string width; "height", "14"; cls shade ] [] ]

    el
        "svg"
        [ cls "lane"
          "viewBox", "0 0 1000 14"
          "preserveAspectRatio", "none"
          "role", "img"
          "aria-label", count report.Incidents.Length "drop" ]
        (el "rect" [ "x", "0"; "y", "0"; "width", "1000"; "height", "14"; cls "up" ] [] :: marks)

let private callRow (clock: Clock) (call: DeviceCall) =
    let report = call.Report
    let zone = zoned clock report.TimeZone report.StartedAt
    let start = zone.At report.StartedAt

    let verdict =
        match blames report.Connection report.Incidents with
        | [] when report.EndedAt.IsNone -> "Not finished"
        | [] -> "No trouble"
        | [ blame ] -> label blame
        | _ -> "Several causes"

    el
        "a"
        [ cls "row call"; "href", $"/calls/{call.Id}" ]
        [ el "span" [ cls "when" ] [ text $"{weekdayDate start}, {clockTime start}" ]
          lane report
          el "span" [ cls (if report.Incidents.IsEmpty then "meta" else "") ] [ text verdict ] ]

let private dateRange (clock: Clock) (calls: DeviceCall list) =
    let day (call: DeviceCall) =
        let zone = zoned clock call.Report.TimeZone call.Report.StartedAt
        monthDay (zone.At call.Report.StartedAt)

    match calls with
    | [] -> None
    | newest :: _ ->
        let oldest = List.last calls
        let first, last = day oldest, day newest
        Some(if first = last then first else $"{first} to {last}")

let private deviceSheet (clock: Clock) (now: Instant) (device: DeviceView) =
    let calls = device.Calls |> List.sortByDescending (fun call -> call.Report.StartedAt)
    let drops = dropsOf clock calls

    let subtitle =
        match dateRange clock calls with
        | Some range -> $"{device.Name}'s calls, {range}. {lastSeen now device}"
        | None -> lastSeen now device

    let recent = calls |> List.truncate shownCalls
    let older = calls |> List.skip recent.Length

    sheet
        [ yield el "h1" [] [ text (Pattern.headline device.Name calls.Length drops) ]
          yield el "p" [ cls "meta" ] [ text subtitle ]
          if not calls.IsEmpty then
              for line in Pattern.summary drops do
                  yield el "p" [] [ text line ]

              if not drops.IsEmpty then
                  yield tallyChart (Pattern.tally drops)

              yield
                  el
                      "h2"
                      []
                      [ text "Calls"
                        tip
                            "What the bars show"
                            "Each bar is one call from start to finish. Red is no internet, amber is too slow for video." ]

              yield el "div" [] [ for call in recent -> callRow clock call ]

              if not older.IsEmpty then
                  yield
                      el
                          "details"
                          []
                          (el "summary" [] [ text (count older.Length "older call") ]
                           :: [ for call in older -> callRow clock call ])

              yield
                  el
                      "div"
                      [ cls "key" ]
                      [ for shade, meaning in [ "up", "Working"; "slow", "Too slow for video"; "out", "No internet" ] ->
                            el "span" [] [ el "i" [ cls $"sw {shade}" ] []; text meaning ] ]

              yield el "h2" [] [ text $"What to have {device.Name} do" ]
              yield stepList (Pattern.steps drops) ]

let render (nonce: string) (clock: Clock) (now: Instant) (devices: DeviceView list) =
    let visible =
        devices
        |> List.filter (fun device -> device.RevokedAt.IsNone || not device.Calls.IsEmpty)
        |> List.sortByDescending (fun device ->
            match device.Calls with
            | [] -> device.LinkedAt
            | calls -> calls |> List.map (fun call -> call.Report.StartedAt) |> List.max)

    let body =
        match visible with
        | [] ->
            [ sheet
                  [ el "h1" [] [ text "No one is sharing yet" ]
                    el
                        "p"
                        []
                        [ text "Make a join link on the "
                          el "a" [ "href", "/links" ] [ text "Devices page" ]
                          text " and send it to them." ] ] ]
        | _ -> visible |> List.map (deviceSheet clock now)

    page nonce OwnerNav "Call reports" body
