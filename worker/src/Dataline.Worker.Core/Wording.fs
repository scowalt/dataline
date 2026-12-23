module Dataline.Worker.Core.Wording

open Dataline.Worker.Core.Report

type Blame =
    | OnModemOrLine
    | OnWifi
    | OnWifiOrRouter
    | OnRouter
    | OnIsp
    | Unclear

let blameOf (culprit: Culprit) =
    match culprit with
    | WifiAtFault -> OnWifi
    | WifiOrRouterAtFault -> OnWifiOrRouter
    | RouterAtFault -> OnRouter
    | ModemOrLine _ -> OnModemOrLine
    | IspAtFault -> OnIsp
    | Undetermined _ -> Unclear

let label (blame: Blame) =
    match blame with
    | OnModemOrLine -> "Modem or ISP line"
    | OnWifi -> "Wi‑Fi"
    | OnWifiOrRouter -> "Wi‑Fi or router"
    | OnRouter -> "Router"
    | OnIsp -> "ISP's network"
    | Unclear -> "Cause not clear"

let phrase (blame: Blame) =
    match blame with
    | OnModemOrLine -> "the modem or the ISP's line"
    | OnWifi -> "the Wi‑Fi"
    | OnWifiOrRouter -> "the Wi‑Fi or the router"
    | OnRouter -> "the router"
    | OnIsp -> "the ISP's network"
    | Unclear -> "unclear"

let count (n: int) (unit: string) =
    if n = 1 then $"1 {unit}" else $"{n} {unit}s"

let private times (n: int) =
    match n with
    | 1 -> "once"
    | 2 -> "twice"
    | n -> $"{n} times"

let private trouble (severities: Severity list) =
    match List.distinct severities with
    | [ Outage ] -> "cut out"
    | [ Degraded ] -> "was too slow for video"
    | _ -> "had trouble"

let severityText (severity: Severity) (during: Measure option) =
    match severity with
    | Outage -> "No internet"
    | Degraded ->
        let lost =
            during
            |> Option.bind (fun measure -> measure.Legs |> List.tryFind (fun stat -> stat.Leg = InternetLeg))
            |> Option.bind (fun stat -> stat.LossPercent)
            |> Option.filter (fun percent -> percent >= 1.0)

        match lost with
        | Some percent -> $"Too slow for video, {int (round (min percent 100.0))}%% of data lost"
        | None -> "Too slow for video"

let blames (incidents: Incident list) =
    incidents |> List.map (fun incident -> blameOf incident.Culprit) |> List.distinct

let headline (name: string) (finished: bool) (incidents: Incident list) =
    let n = incidents.Length
    let severities = incidents |> List.map (fun incident -> incident.Severity)
    let verb = trouble severities

    match blames incidents with
    | [] -> if finished then "No trouble on this call" else "No trouble so far on this call"
    | [ OnWifi ] -> $"{name}'s Wi‑Fi {verb} {times n}"
    | [ OnWifiOrRouter ] -> $"{name}'s Wi‑Fi or router {verb} {times n}"
    | [ OnRouter ] -> $"{name}'s router {verb} {times n}"
    | [ OnModemOrLine ] -> $"{name}'s modem or the ISP's line {verb} {times n}"
    | [ OnIsp ] -> $"The ISP's network {verb} {times n}"
    | [ Unclear ] -> $"{name}'s call {verb} {times n}, and the cause isn't clear"
    | several when List.contains Unclear several -> $"{n} drops on this call, not all with a clear cause"
    | _ -> $"{n} drops on this call, with different causes"

let strongSignal = -67.0
let weakSignal = -75.0

let signalWord (dbm: float) =
    if dbm >= strongSignal then "Strong"
    elif dbm >= weakSignal then "Fair"
    else "Weak"

let private cable (connection: Connection) =
    match connection with
    | Wired -> "cable"
    | Wifi
    | OtherConnection -> "Wi‑Fi"

let legName (leg: Leg) =
    match leg with
    | RouterLeg -> "Router"
    | HomeBoxLeg -> "Modem"
    | IspEdgeLeg -> "ISP's first machine"
    | InternetLeg -> "Internet"

let private legInSentence (leg: Leg) =
    match leg with
    | RouterLeg -> "the router"
    | HomeBoxLeg -> "the modem"
    | IspEdgeLeg -> "the ISP's first machine"
    | InternetLeg -> "the internet"

type Answer =
    | Answered
    | Silent
    | NotMeasured

let meaningful (report: CallReport) (leg: Leg) =
    report.Legs
    |> List.exists (fun setup -> setup.Leg = leg && setup.AnsweredWhenHealthy)

let answerDuring (report: CallReport) (incident: Incident) (leg: Leg) =
    let stat =
        incident.During
        |> Option.bind (fun measure -> measure.Legs |> List.tryFind (fun stat -> stat.Leg = leg))

    match stat with
    | None -> NotMeasured
    | Some stat ->
        let allLost =
            match stat.LossPercent with
            | Some percent -> percent >= 100.0
            | None -> stat.MedianMs.IsNone

        let silenceCounts =
            leg = InternetLeg
            || incident.Culprit = Undetermined(Some NoHealthyBaseline)
            || meaningful report leg

        if not allLost then Answered
        elif silenceCounts then Silent
        else NotMeasured

let private joined (items: string list) =
    match List.rev items with
    | [] -> ""
    | [ only ] -> only
    | last :: rest -> (rest |> List.rev |> String.concat ", ") + " and " + last

let private sentenceCase (value: string) =
    if value = "" then value else value.Substring(0, 1).ToUpperInvariant() + value.Substring 1

let knownFacts (report: CallReport) (incident: Incident) =
    let all = [ RouterLeg; HomeBoxLeg; IspEdgeLeg; InternetLeg ]
    let having answer = all |> List.filter (fun leg -> answerDuring report incident leg = answer)

    let part (verb: string) (legs: Leg list) =
        match legs with
        | [] -> []
        | _ -> [ $"{legs |> List.map legInSentence |> joined} {verb}" ]

    match part "answered" (having Answered) @ part "didn't answer" (having Silent) with
    | [] -> None
    | parts -> Some(sentenceCase (String.concat ", and " parts) + ".")

let private unclearReason (reason: UnclearReason option) =
    match reason with
    | Some NoHealthyBaseline ->
        "The call started with the connection already down, so dataline had nothing working to compare with."
    | Some RouterNeverAnswered ->
        "The router ignores dataline's checks even when all is well, so its silence says nothing."
    | Some IspEdgeUnknown ->
        "The ISP's first machine never answered, so the modem, the line and the ISP can't be told apart."
    | Some VpnOn -> "A VPN hid the path, so dataline couldn't see which part failed."
    | None -> "dataline couldn't tell which part failed."

let private homeBoxSentence (incidents: Incident list) =
    let answers =
        incidents
        |> List.choose (fun incident ->
            match incident.Culprit with
            | ModemOrLine answered -> Some answered
            | _ -> None)

    let during = if incidents.Length = 1 then "during the drop" else "during a drop"

    if List.contains (Some true) answers then
        $"The modem still answered {during}, which points to the line more than the modem."
    elif List.contains (Some false) answers then
        "The modem's page didn't answer either. That is weak evidence, because some routers can't reach it once the line is down, so it could be the modem or the line."
    else
        "There was no separate modem to check, which may mean the modem and router are one box."

let private weakestSignal (incidents: Incident list) =
    incidents
    |> List.choose (fun incident -> incident.During |> Option.bind (fun measure -> measure.WifiSignalDBm))
    |> function
        | [] -> None
        | signals -> Some(List.min signals)

let reason (report: CallReport) (blame: Blame) (incidents: Incident list) =
    let link = cable report.Connection
    let slow = incidents |> List.forall (fun incident -> incident.Severity = Degraded)
    let every = match incidents.Length with
                | 1 -> "during the drop"
                | 2 -> "both times"
                | _ -> "every time"

    match blame with
    | OnWifi ->
        let signal =
            match report.Connection, weakestSignal incidents with
            | Wired, _
            | _, None -> ""
            | _, Some dbm ->
                $" The signal was {(signalWord dbm).ToLowerInvariant()}, {int (round dbm)} dBm at its lowest."

        $"The trouble was between the Mac and the router, on the {link}.{signal}"
    | OnWifiOrRouter ->
        "The Mac lost its Wi‑Fi connection while the signal was strong. That happens when the router restarts or loses power, and also when the Wi‑Fi itself fails, so it could be either one."
    | OnRouter ->
        let what = if slow then "was slow to answer" else "stopped answering"
        $"The Mac was still connected by {link}, but the router {what}."
    | OnModemOrLine -> $"The {link} and router kept working {every}. {homeBoxSentence incidents}"
    | OnIsp ->
        $"The {link}, router and connection to the ISP kept working {every}. The trouble was further along, in the ISP's own network."
    | Unclear ->
        let facts =
            match incidents with
            | first :: _ ->
                knownFacts report first
                |> Option.map (fun known ->
                    let lead = if incidents.Length = 1 then "During the drop" else "During the first drop"
                    let clause = known.Substring(0, 1).ToLowerInvariant() + known.Substring 1
                    $" {lead}, {clause}")
                |> Option.defaultValue ""
            | [] -> ""

        let why =
            incidents
            |> List.map (fun incident ->
                match incident.Culprit with
                | Undetermined reason -> unclearReason reason
                | _ -> unclearReason None)
            |> List.distinct
            |> String.concat " "

        why + facts

type Condition =
    | Fine
    | Broken
    | Unsure

type Part =
    | MacPart
    | RouterPart
    | ModemPart
    | IspPart
    | InternetPart

type ChainNode =
    { Part: Part
      Name: string
      Status: string
      Condition: Condition }

type Chain =
    { Nodes: ChainNode list
      Links: Condition list }

let chain (report: CallReport) (blame: Blame) (incidents: Incident list) : Chain =
    let first = List.tryHead incidents
    let slow = incidents |> List.forall (fun incident -> incident.Severity = Degraded)
    let silent = if slow then "Slow" else "Silent"

    let macStatus =
        match report.Connection with
        | Wired -> "Cable"
        | _ ->
            match weakestSignal incidents with
            | Some dbm -> $"{signalWord dbm} Wi‑Fi"
            | None -> "Wi‑Fi"

    let node part name status condition =
        { Part = part
          Name = name
          Status = status
          Condition = condition }

    let mac = node MacPart "Mac" macStatus Fine
    let router status condition = node RouterPart "Router" status condition
    let modem status condition = node ModemPart "Modem" status condition
    let isp status condition = node IspPart "ISP" status condition
    let internet status = node InternetPart "Internet" status Unsure
    let beyond = "Not reached"

    match blame with
    | OnWifi ->
        { Nodes = [ mac; router beyond Unsure; modem beyond Unsure; isp beyond Unsure; internet beyond ]
          Links = [ Broken; Unsure; Unsure; Unsure ] }
    | OnWifiOrRouter ->
        { Nodes = [ mac; router "Lost" Broken; modem beyond Unsure; isp beyond Unsure; internet beyond ]
          Links = [ Broken; Unsure; Unsure; Unsure ] }
    | OnRouter ->
        { Nodes = [ mac; router silent Broken; modem beyond Unsure; isp beyond Unsure; internet beyond ]
          Links = [ Fine; Unsure; Unsure; Unsure ] }
    | OnModemOrLine ->
        let answered =
            incidents
            |> List.choose (fun incident ->
                match incident.Culprit with
                | ModemOrLine answered -> answered
                | _ -> None)

        let modemNode, toModem =
            if List.contains true answered then modem "Answered" Fine, Fine
            elif List.contains false answered then modem "No answer" Unsure, Unsure
            else modem "Not checked" Unsure, Unsure

        { Nodes = [ mac; router "Answered" Fine; modemNode; isp silent Broken; internet beyond ]
          Links = [ Fine; toModem; Broken; Unsure ] }
    | OnIsp ->
        let modemNode =
            match first |> Option.map (fun incident -> answerDuring report incident HomeBoxLeg) with
            | Some Answered -> modem "Answered" Fine
            | _ -> modem "Not checked" Unsure

        { Nodes =
            [ mac
              router "Answered" Fine
              modemNode
              isp (if slow then "Slow inside" else "Failing inside") Broken
              internet beyond ]
          Links = [ Fine; Fine; Fine; Broken ] }
    | Unclear ->
        let known (leg: Leg) =
            match first |> Option.map (fun incident -> answerDuring report incident leg) with
            | Some Answered -> "Answered", Fine
            | Some Silent -> "No answer", Unsure
            | _ -> "Unknown", Unsure

        let routerStatus, routerCondition = known RouterLeg
        let modemStatus, modemCondition = known HomeBoxLeg
        let ispStatus, ispCondition = known IspEdgeLeg
        let internetStatus, internetCondition = known InternetLeg

        { Nodes =
            [ mac
              router routerStatus routerCondition
              modem modemStatus modemCondition
              isp ispStatus ispCondition
              { internet internetStatus with Condition = internetCondition } ]
          Links = [ Unsure; Unsure; Unsure; Unsure ] }

type Step = { Title: string; Detail: string }

let private step title detail = { Title = title; Detail = detail }

let private blameSteps (at: string) (blame: Blame) =
    match blame with
    | OnWifi ->
        [ step "Move closer to the router for calls" "Fewer walls in between helps too."
          step "Use the 5 GHz network if the router has one" "Fewer neighbors' networks get in its way."
          step "If it keeps happening, use a cable for calls" "A cable to the router takes Wi‑Fi out of the picture." ]
    | OnWifiOrRouter ->
        [ step
              $"Check whether the router restarted at {at}"
              "Its lights would have gone off or started blinking again."
          step "If it did, check its power" "A snug plug at both ends. If it keeps restarting, replace it."
          step "If it stayed on, the Wi‑Fi failed" "Move closer for calls, or use a cable to the router." ]
    | OnRouter ->
        [ step "Restart the router once" "Unplug it for 30 seconds, then give it a few minutes."
          step "Give the router some air" "Nothing stacked on it. A hot router can stop answering."
          step "If it stops answering again, replace it" "If the ISP supplied it, ask them for a new one." ]
    | OnModemOrLine ->
        [ step "Check the cable into the modem" "It should be finger‑tight at the modem and at the wall."
          step "Restart the modem once" "Unplug it for 30 seconds. Wait until its Online light is steady."
          step "If it drops again, contact the ISP" "Give them the times below and ask them to check the line." ]
    | OnIsp ->
        [ step "Check the ISP's outage page" "This trouble was outside the home."
          step "If it happens again, contact the ISP" "Give them the times below." ]
    | Unclear -> []

let private unclearSteps (incidents: Incident list) =
    incidents
    |> List.map (fun incident ->
        match incident.Culprit with
        | Undetermined(Some VpnOn) ->
            step "Turn the VPN off for the next call" "With it off, dataline can see each part of the path."
        | Undetermined(Some NoHealthyBaseline) ->
            step
                "Note whether the internet worked before the next call"
                "dataline needs to see it working to tell what stopped."
        | _ -> step "Nothing to change yet" "Keep the times below in case it keeps happening.")
    |> List.distinct

let steps (clockTimeOf: Time.Instant -> string) (incidents: Incident list) =
    match blames incidents |> List.filter (fun blame -> blame <> Unclear) with
    | [] -> unclearSteps incidents
    | known ->
        known
        |> List.collect (fun blame ->
            let times =
                incidents
                |> List.filter (fun incident -> blameOf incident.Culprit = blame)
                |> List.map (fun incident -> clockTimeOf incident.StartedAt)
                |> joined

            blameSteps times blame)
        |> List.distinct
