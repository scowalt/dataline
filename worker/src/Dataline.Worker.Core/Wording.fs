module Dataline.Worker.Core.Wording

open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Meaning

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

let blames (connection: Connection) (incidents: Incident list) =
    incidents |> List.map (fun incident -> (meaningOf connection incident).Blame) |> List.distinct

let headline (name: string) (finished: bool) (connection: Connection) (incidents: Incident list) =
    let n = incidents.Length
    let severities = incidents |> List.map (fun incident -> incident.Severity)
    let verb = trouble severities

    match blames connection incidents with
    | [] -> if finished then "No trouble on this call" else "No trouble so far on this call"
    | [ OnWifi ] -> $"{name}'s Wi‑Fi {verb} {times n}"
    | [ OnWifiOrRouter ] -> $"{name}'s Wi‑Fi or router {verb} {times n}"
    | [ OnRouter ] -> $"{name}'s router {verb} {times n}"
    | [ OnCableOrRouter ] -> $"{name}'s cable or router {verb} {times n}"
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

    let answered = having Answered |> List.filter (fun leg -> leg <> InternetLeg)

    match part "answered" answered @ part "didn't answer" (having Silent) with
    | [] -> None
    | parts -> Some(sentenceCase (String.concat ", and " parts) + ".")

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

let private linkLostInAll (incidents: Incident list) =
    match incidents |> List.map (fun incident -> incident.LinkLost) |> List.distinct with
    | [ same ] -> same
    | _ -> None

let private sharedLink (report: CallReport) (incidents: Incident list) =
    match incidents |> List.map (linkOf report.Connection) |> List.distinct with
    | [ same ] -> same
    | _ -> OtherConnection

let reason (report: CallReport) (blame: Blame) (incidents: Incident list) =
    let connection = sharedLink report incidents
    let slow = incidents |> List.forall (fun incident -> incident.Severity = Degraded)
    let every = match incidents.Length with
                | 1 -> "during the drop"
                | 2 -> "both times"
                | _ -> "every time"

    match blame with
    | OnWifi ->
        let link, signal =
            match connection with
            | Wifi ->
                "Wi‑Fi",
                weakestSignal incidents
                |> Option.map (fun dbm ->
                    $" The signal was {(signalWord dbm).ToLowerInvariant()}, {int (round dbm)} dBm at its lowest.")
                |> Option.defaultValue ""
            | Wired -> "cable", ""
            | OtherConnection -> "connection", ""

        $"The trouble was between the Mac and the router, on the {link}.{signal}"
    | OnWifiOrRouter ->
        match linkLostInAll incidents with
        | Some true ->
            "The Mac lost its Wi‑Fi connection, and dataline couldn't tell whether the Wi‑Fi or the router was at fault."
        | Some false ->
            "The Mac stayed connected to Wi‑Fi, but the trouble started between it and the router, and dataline couldn't tell which of the two it was."
        | None -> "The Wi‑Fi or the router failed, and dataline couldn't tell which of the two it was."
    | OnRouter ->
        let what = if slow then "was slow to answer" else "stopped answering"

        match connection with
        | Wifi ->
            "The Wi‑Fi network disappeared while the signal was good and stayed gone, which happens when a router restarts or loses power."
        | Wired
        | OtherConnection when linkLostInAll incidents = Some false ->
            let by = if connection = Wired then " by cable" else ""
            $"The Mac was still connected{by}, but the router {what}."
        | Wired
        | OtherConnection -> $"The router {what}."
    | OnCableOrRouter ->
        if linkLostInAll incidents = Some true then
            "The Mac lost its network connection altogether, not just the internet. On a cable that means the cable, one of its plugs, or a router without power."
        else
            "Either the router stopped answering or the Mac lost its connection to it. dataline didn't record which, so it could be the cable, its plugs or the router."
    | OnModemOrLine ->
        let kept =
            match connection with
            | Wifi -> "The Wi‑Fi and router"
            | Wired -> "The cable and router"
            | OtherConnection -> "The router"

        $"{kept} kept working {every}. {homeBoxSentence incidents}"
    | OnIsp ->
        let kept =
            match connection with
            | Wifi -> "The Wi‑Fi, router and connection to the ISP"
            | Wired -> "The cable, router and connection to the ISP"
            | OtherConnection -> "The router and the connection to the ISP"

        $"{kept} kept working {every}. The trouble was further along, in the ISP's own network."
    | Unclear when
        incidents
        |> List.forall (fun incident -> (meaningOf report.Connection incident).Fix = KeepPhoneInSignal)
        ->
        hotspotWhy incidents.Length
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
            |> List.choose (fun incident -> (meaningOf report.Connection incident).WhyUnclear)
            |> List.distinct
            |> String.concat " "

        why + facts

let private poorLatencyMs = 300.0
let private poorLossPercent = 3.0

let private answeredSlowly (leg: Leg) (incident: Incident) =
    incident.During
    |> Option.bind (fun measure -> measure.Legs |> List.tryFind (fun stat -> stat.Leg = leg))
    |> Option.exists (fun stat ->
        defaultArg stat.MedianMs 0.0 > poorLatencyMs
        || defaultArg stat.LossPercent 0.0 > poorLossPercent)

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
        match sharedLink report incidents with
        | Wired -> "Cable"
        | OtherConnection -> "Connected"
        | Wifi ->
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

    let beyond (leg: Leg) =
        match first |> Option.map (fun incident -> answerDuring report incident leg) with
        | Some Answered when slow -> "Slow"
        | _ -> "Not reached"

    let pastRouter =
        [ modem (beyond HomeBoxLeg) Unsure; isp (beyond IspEdgeLeg) Unsure; internet (beyond InternetLeg) ]

    let brokenAtRouter (status: string) (link: Condition) =
        { Nodes = mac :: router status Broken :: pastRouter
          Links = [ link; Unsure; Unsure; Unsure ] }

    let lost = linkLostInAll incidents = Some true

    match blame with
    | OnWifi ->
        { Nodes = mac :: router (beyond RouterLeg) Unsure :: pastRouter
          Links = [ Broken; Unsure; Unsure; Unsure ] }
    | OnWifiOrRouter -> brokenAtRouter (if lost then "Lost" else silent) Broken
    | OnRouter ->
        match sharedLink report incidents with
        | Wifi -> brokenAtRouter "Lost" Broken
        | Wired
        | OtherConnection ->
            match linkLostInAll incidents with
            | Some true -> brokenAtRouter "Lost" Broken
            | Some false -> brokenAtRouter silent Fine
            | None -> brokenAtRouter silent Unsure
    | OnCableOrRouter ->
        if lost then
            brokenAtRouter "Lost" Broken
        else
            brokenAtRouter silent Unsure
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

        { Nodes = [ mac; router "Answered" Fine; modemNode; isp silent Broken; internet (beyond InternetLeg) ]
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
              internet (beyond InternetLeg) ]
          Links = [ Fine; Fine; Fine; Broken ] }
    | Unclear ->
        let answer (leg: Leg) =
            first
            |> Option.map (fun incident -> answerDuring report incident leg)
            |> Option.defaultValue NotMeasured

        let known (leg: Leg) =
            match answer leg with
            | Answered when first |> Option.exists (answeredSlowly leg) -> "Slow", Unsure
            | Answered -> "Answered", Fine
            | Silent -> "No answer", Unsure
            | NotMeasured -> "Unknown", Unsure

        let routerStatus, routerCondition = known RouterLeg
        let modemStatus, modemCondition = known HomeBoxLeg
        let ispStatus, ispCondition = known IspEdgeLeg

        let internetStatus =
            match answer InternetLeg with
            | Silent -> "No answer"
            | _ when slow -> "Slow"
            | Answered -> "Failing"
            | NotMeasured -> "No answer"

        { Nodes =
            [ mac
              router routerStatus routerCondition
              modem modemStatus modemCondition
              isp ispStatus ispCondition
              { internet internetStatus with Condition = Broken } ]
          Links = [ Unsure; Unsure; Unsure; Unsure ] }

let steps (clockTimeOf: Time.Instant -> string) (connection: Connection) (incidents: Incident list) =
    let onHotspot, atHome =
        incidents
        |> List.partition (fun incident -> (meaningOf connection incident).Fix = KeepPhoneInSignal)

    let found =
        atHome |> List.groupBy (fun incident -> (meaningOf connection incident).Fix)

    let chosen =
        match found |> List.filter (fun (fix, _) -> fix <> KeepTimes) with
        | [] -> found
        | useful -> useful

    let contact, atHand =
        chosen
        |> List.collect (fun (fix, drops) ->
            let times = drops |> List.map (fun incident -> clockTimeOf incident.StartedAt) |> joined
            stepsFor (Some times) fix)
        |> List.distinctBy (fun step -> step.Title)
        |> List.partition (fun step -> step.Title = askIspTitle)

    let once =
        if List.contains restartRouter atHand then
            atHand |> List.filter (fun step -> step <> restartIfStillDropping)
        else
            atHand

    let phone = if onHotspot.IsEmpty then [] else [ hotspotStep onHotspot.Length ]

    once @ contact @ phone
