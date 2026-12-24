module Dataline.Worker.Core.ReportPage

open Dataline.Worker.Core.Html
open Dataline.Worker.Core.Layout
open Dataline.Worker.Core.Meaning
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Time
open Dataline.Worker.Core.Wording

type CallView = { Name: string; Report: CallReport }

let appName (app: string) = if app = "zoom" then "Zoom" else app

let private rounded (unit: string) (value: float option) =
    match value with
    | Some v -> $"{string (round v)}{unit}"
    | None -> "no reply"

let private severityClass (severity: Severity) =
    match severity with
    | Outage -> "out"
    | Degraded -> "slow"

let private incidentLength (incident: Incident) =
    match incident.EndedAt with
    | Some ended -> duration (ended - incident.StartedAt)
    | None -> "no end sent"

let private dropList (zone: Zoned) (mixed: bool) (connection: Connection) (incidents: Incident list) =
    el
        "div"
        []
        [ for incident in incidents ->
              el
                  "div"
                  [ cls (if mixed then "row drop named" else "row drop") ]
                  [ yield el "i" [ cls $"sw {severityClass incident.Severity}" ] []
                    yield el "span" [] [ text (exactTime (zone.At incident.StartedAt)) ]
                    yield el "span" [] [ text (severityText incident.Severity incident.During) ]
                    if mixed then
                        yield el "span" [] [ text (label (meaningOf connection incident).Blame) ]
                    yield el "span" [] [ text (incidentLength incident) ] ] ]

let private factsTable (rows: (Node list * string) list) =
    el
        "table"
        [ cls "facts" ]
        [ el
              "tbody"
              []
              [ for heading, value in rows -> el "tr" [] [ el "th" [] heading; el "td" [] [ text value ] ] ] ]

let private legStatText (stat: LegStat) =
    let delay =
        match stat.MedianMs with
        | Some ms -> $"answered in {string (round ms)} ms"
        | None -> "no reply"

    match stat.LossPercent with
    | Some lost -> $"{delay}, {string (round lost)}%% lost"
    | None -> delay

let private measureTable (title: string) (measure: Measure) =
    let signal =
        match measure.WifiSignalDBm with
        | Some dbm ->
            [ [ text "Wi‑Fi signal"
                tip "What dBm means" "Signal strength. -30 is excellent, -67 is fine for calls, below -75 is weak." ],
              $"{signalWord dbm}, {string (round dbm)} dBm" ]
        | None -> []

    let legs =
        [ for stat in measure.Legs -> [ text (legName stat.Leg) ], legStatText stat ]

    [ el "h3" [] [ text title ]; factsTable (signal @ legs) ]

let private seriesTable (samples: Sample list) =
    if samples.IsEmpty then
        []
    else
        let cell (value: float option) =
            match value with
            | Some v -> string (round v)
            | None -> "–"

        let header =
            [ "Second"; "Signal"; "Router"; "Modem"; "ISP"; "Internet" ]

        [ el
              "h3"
              []
              [ text "Second by second"
                tip
                    "What the columns mean"
                    "Second counts from the start of the drop. Signal is Wi‑Fi strength in dBm. The rest are milliseconds each part took to answer. A dash is no reply or no reading." ]
          el
              "div"
              [ cls "scroll" ]
              [ el
                    "table"
                    [ cls "series" ]
                    [ el "thead" [] [ el "tr" [] [ for name in header -> el "th" [] [ text name ] ] ]
                      el
                          "tbody"
                          []
                          [ for sample in samples ->
                                el
                                    "tr"
                                    []
                                    [ el "td" [] [ text (string (round sample.Offset)) ]
                                      el "td" [] [ text (cell sample.SignalDBm) ]
                                      el "td" [] [ text (cell sample.RouterMs) ]
                                      el "td" [] [ text (cell sample.HomeBoxMs) ]
                                      el "td" [] [ text (cell sample.IspEdgeMs) ]
                                      el "td" [] [ text (cell sample.InternetMs) ] ] ] ] ] ]

let private traceTables (zone: Zoned) (traces: Trace list) =
    [ for trace in traces do
          yield el "h3" [] [ text $"Route at {exactTime (zone.At trace.At)}" ]

          yield
              factsTable
                  [ for hop in trace.Hops ->
                        let address = defaultArg hop.Address "no reply"
                        [ text $"Step {string hop.Ttl}: {address}" ], rounded " ms" hop.Ms ] ]

let private connectionName (connection: Connection) =
    match connection with
    | Wifi -> "Wi‑Fi"
    | Wired -> "Cable"
    | OtherConnection -> "Other"

let private callFacts (report: CallReport) =
    let provider =
        match report.Provider with
        | Some provider ->
            let asn =
                provider.Asn |> Option.map (fun asn -> $" (AS{string asn})") |> Option.defaultValue ""

            defaultArg provider.Name "Unnamed" + asn
        | None -> "Not known"

    let legs =
        [ for leg in report.Legs ->
              let healthy =
                  if leg.AnsweredWhenHealthy then "" else ", didn't answer even when things worked"

              [ text (legName leg.Leg) ], defaultArg leg.Address "no address" + healthy ]

    [ el "h3" [] [ text "This Mac" ]
      factsTable (
          [ if report.Incidents.IsEmpty then
                [ text "Connection" ], connectionName report.Connection
            [ text "VPN" ], (if report.Vpn then "On" else "Off")
            [ text "Internet provider" ], provider
            [ text "dataline version" ], report.AppVersion ]
          @ legs
      ) ]

let private measurements (zone: Zoned) (report: CallReport) =
    let perDrop =
        report.Incidents
        |> List.collect (fun incident ->
            [ yield el "h2" [] [ text $"Drop at {exactTime (zone.At incident.StartedAt)}" ]
              yield factsTable [ [ text "Connection" ], connectionName (linkOf report.Connection incident) ]
              match incident.During with
              | Some measure -> yield! measureTable "While it was down or slow" measure
              | None -> ()
              match incident.After with
              | Some measure -> yield! measureTable "After it came back" measure
              | None -> ()
              yield! seriesTable incident.Series
              yield! traceTables zone incident.Traces ])

    el "details" [] (el "summary" [] [ text "All measurements" ] :: callFacts report @ perDrop)

let private callTimes (zone: Zoned) (report: CallReport) =
    let start = zone.At report.StartedAt

    match report.EndedAt with
    | Some ended -> $"{weekdayDate start}, {span start (zone.At ended)}"
    | None -> $"{weekdayDate start}, started {clockTime start}"

let render (nonce: string) (clock: Clock) (view: CallView) =
    let report = view.Report
    let zone = zoned clock report.TimeZone report.StartedAt
    let finished = report.EndedAt.IsSome
    let title = headline view.Name finished report.Connection report.Incidents
    let mixed = (blames report.Connection report.Incidents).Length > 1

    let sections =
        report.Incidents
        |> List.groupBy (fun incident ->
            let meaning = meaningOf report.Connection incident
            meaning.Blame, linkOf report.Connection incident, meaning.WhyUnclear)

    let explain (blame: Blame) (incidents: Incident list) =
        let why = el "p" [] [ text (reason report blame incidents) ]

        if (meaningOf report.Connection incidents.Head).Fix = KeepPhoneInSignal then
            [ why ]
        else
            [ why; chainPicture (chain report blame incidents) ]

    let explanation =
        match sections with
        | [] ->
            let text_ =
                if finished then "The internet stayed up for the whole call. There is nothing to do."
                else "Nothing has dropped in what dataline has sent so far."

            [ el "p" [] [ text text_ ] ]
        | [ (blame, _, _), incidents ] -> explain blame incidents
        | several ->
            [ for (blame, _, _), incidents in several do
                  let at =
                      incidents
                      |> List.map (fun incident -> clockTime (zone.At incident.StartedAt))
                      |> String.concat ", "

                  yield el "h2" [] [ text $"{label blame} at {at}" ]
                  yield! explain blame incidents ]

    let advice =
        match steps (fun instant -> clockTime (zone.At instant)) report.Connection report.Incidents with
        | [] -> []
        | found -> [ el "h2" [] [ text $"What to have {view.Name} do" ]; stepList found ]

    let drops =
        if report.Incidents.IsEmpty then
            []
        else
            [ el "h2" [] [ text "Drops" ]; dropList zone mixed report.Connection report.Incidents ]

    page
        nonce
        OwnerNav
        title
        [ sheet (
              [ yield el "h1" [] [ text title ]
                yield
                    el
                        "p"
                        [ cls "meta" ]
                        [ text $"{view.Name}'s {appName report.App} call, {callTimes zone report} ({zone.Name})" ]
                if not finished then
                    yield el "p" [ cls "meta" ] [ text "dataline hasn't sent the end of this call." ]
                yield! explanation
                yield! advice
                yield! drops
                yield measurements zone report ]
          ) ]
