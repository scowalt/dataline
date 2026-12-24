module Dataline.Worker.Core.Pattern

open Dataline.Worker.Core.Meaning
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Wording

type Drop =
    { At: Time.Instant
      Meaning: Meaning
      Link: Connection
      Day: string }

type Tally = (Blame * int) list

let ispContactThreshold = 3

let private blamed (drops: Drop list) (blame: Blame) =
    drops |> List.filter (fun drop -> drop.Meaning.Blame = blame) |> List.length

let tally (drops: Drop list) : Tally =
    let counted blame = blame, blamed drops blame
    let onlyIfSeen blame = [ counted blame ] |> List.filter (fun (_, found) -> found > 0)

    let known =
        [ for blame in [ OnModemOrLine; OnWifi; OnWifiOrRouter; OnRouter; OnIsp ] -> counted blame ]
        @ onlyIfSeen OnCableOrRouter
        |> List.sortByDescending snd

    known @ onlyIfSeen Unclear

let headline (name: string) (calls: int) (drops: Drop list) =
    let total = drops.Length

    if calls = 0 then
        $"No calls from {name} yet"
    elif total = 0 then
        $"""No drops in {name}'s {count calls "call"}"""
    elif total = 1 then
        "One drop so far"
    else
        let top, most = tally drops |> List.filter (fun (blame, _) -> blame <> Unclear) |> List.maxBy snd
        let unclear = blamed drops Unclear

        if most = total then
            $"All {total} of {name}'s drops were {phrase top}"
        elif most * 2 > total then
            $"{most} of {name}'s {total} drops were {phrase top}"
        elif unclear * 2 > total then
            $"The cause isn't clear for {unclear} of {name}'s {total} drops"
        else
            $"{total} drops for {name}, with no single cause"

let private pastRouter (drops: Drop list) =
    drops |> List.filter (fun drop -> drop.Meaning.Side = PastRouter) |> List.length

let summary (drops: Drop list) : string list =
    let beyond = pastRouter drops

    let home = drops |> List.filter (fun drop -> drop.Meaning.Fix <> KeepPhoneInSignal)

    let verdict =
        if drops.IsEmpty then
            Some "Nothing has dropped."
        elif beyond >= ispContactThreshold then
            Some "Enough to ask the ISP to look into it."
        elif drops.Length = 1 then
            Some "One drop isn't a pattern yet."
        elif beyond > 0 then
            Some $"Not enough yet to call the ISP. That starts at {ispContactThreshold} drops past the router."
        elif not home.IsEmpty && home |> List.forall (fun drop -> drop.Meaning.Side = AtHome) then
            Some "Nothing so far points past the router."
        else
            None

    let unclear =
        drops
        |> List.choose (fun drop -> drop.Meaning.WhyUnclear)
        |> List.countBy id
        |> List.map (fun (why, found) ->
            let said = if why = hotspotWhy 1 then hotspotWhy found else why
            if drops.Length = 1 then said else $"""{count found "drop"}: {said}""")

    Option.toList verdict @ unclear

let private were (n: int) = if n = 1 then "was" else "were"

let private offWifi (found: Drop list) =
    let links =
        found
        |> List.filter (fun drop -> drop.Meaning.Blame = OnRouter)
        |> List.map (fun drop -> drop.Link)
        |> List.distinct

    match links with
    | [ Wired ] -> " on a cable"
    | [ OtherConnection ] -> " on another kind of connection"
    | _ -> " not on Wi‑Fi"

let private detail (splitRouter: bool) (fix: Fix) (found: Drop list) =
    let day = (found |> List.maxBy (fun drop -> drop.At)).Day
    let many = found.Length

    match fix with
    | MoveCloser ->
        if many = 1 then $"Only if the Wi‑Fi drop on {day} happens again."
        else $"{many} drops were on the Wi‑Fi."
    | TellApart ->
        if many = 1 then $"For the Wi‑Fi or router drop on {day}."
        else $"{many} drops were the Wi‑Fi or the router."
    | CheckCable ->
        if many = 1 then $"For the drop on {day}."
        else $"{many} drops were the cable or the router."
    | RestartRouter when splitRouter ->
        let rest = if many = 1 then $", on {day}." else ". If it keeps dropping, replace it."
        $"""{count many "drop"}{offWifi found} {were many} the router{rest}"""
    | RestartRouter ->
        if many = 1 then $"Only if the router drop on {day} happens again."
        else $"{many} drops were the router. If it keeps dropping, replace it."
    | CheckRouterPower when splitRouter ->
        let on = if many = 1 then $", on {day}," else ","
        $"""{count many "drop"} on Wi‑Fi {were many} the router{on} when the network disappeared."""
    | CheckRouterPower ->
        if many = 1 then $"The Wi‑Fi network disappeared on {day}."
        else $"The Wi‑Fi network disappeared on {many} drops."
    | CheckModemCable ->
        if many = 1 then $"For the drop on {day}."
        else $"{many} drops were the modem or the ISP's line."
    | CheckOutages ->
        if many = 1 then $"For the drop on {day}."
        else $"{many} drops were in the ISP's network."
    | TurnVpnOff ->
        if many = 1 then $"A VPN hid the path on {day}."
        else $"A VPN hid the path on {many} drops."
    | NoteBeforeCall ->
        if many = 1 then $"The call on {day} started with the connection already down."
        else $"{many} drops started with the connection already down."
    | KeepPhoneInSignal ->
        let seen =
            if many = 1 then $"For the drop on {day}."
            else $"{many} drops were on a phone's hotspot."

        $"{seen} {(hotspotStep many).Detail}"
    | AskIsp
    | KeepTimes -> "Open the reports for what was known during each drop."

let private sharedRestartDetail (splitRouter: bool) (found: Drop list) =
    let router = blamed found OnRouter
    let either = blamed found OnWifiOrRouter
    let where = if splitRouter then offWifi found else ""
    let advice = if router > 1 then ", so replace the router if it keeps dropping" else ""

    $"""{count router "drop"}{where} {were router} the router and {either} {were either} the Wi‑Fi or the router{advice}."""

let private contactStep (drops: Drop list) =
    let line = blamed drops OnModemOrLine
    let isp = blamed drops OnIsp
    let beyond = pastRouter drops

    let unplaced =
        match beyond - line - isp with
        | 0 -> ""
        | found -> $", {found} at a place dataline couldn't tell"

    { Title =
        if isp > 0 && line = 0 then "Contact the ISP about outages on their side"
        else "Contact the ISP and ask for a line check"
      Detail =
        $"{beyond} drops with times, all past a working router: {line} on the modem or line, {isp} in the ISP's network{unplaced}." }

let steps (drops: Drop list) : Step list =
    match drops with
    | [] -> [ { Title = "Nothing to do"; Detail = "No call has had trouble." } ]
    | _ ->
        let beyond = pastRouter drops

        let onHotspot, atHome =
            drops |> List.partition (fun drop -> drop.Meaning.Fix = KeepPhoneInSignal)

        let contact = if beyond >= ispContactThreshold then [ contactStep drops ] else []

        let has (fix: Fix) = atHome |> List.exists (fun drop -> drop.Meaning.Fix = fix)
        let splitRouter = has RestartRouter && has CheckRouterPower

        let fixes =
            atHome
            |> List.groupBy (fun drop -> drop.Meaning.Fix)
            |> List.filter (fun (fix, _) -> fix <> AskIsp && fix <> KeepTimes)
            |> List.sortByDescending (fun (_, found) -> found.Length)
            |> List.groupBy (fun (fix, _) -> (stepsFor None fix).Head.Title)
            |> List.map (fun (title, same) ->
                { Title = title
                  Detail =
                    match same with
                    | [ fix, found ] -> detail splitRouter fix found
                    | _ -> sharedRestartDetail splitRouter (List.collect snd same) })

        let wait =
            if beyond > 0 && beyond < ispContactThreshold then
                let seen =
                    if drops.Length = 1 then "This drop points past the router."
                    elif beyond = 1 then $"1 of {drops.Length} drops points past the router."
                    else $"{beyond} of {drops.Length} drops point past the router."

                [ { Title = "No need to contact the ISP yet"
                    Detail = $"{seen} From the third, ask the ISP to check." } ]
            else
                []

        let home =
            match contact @ fixes @ wait with
            | [] when not atHome.IsEmpty ->
                [ { Title = "Nothing to change yet"
                    Detail = "Open the reports for what was known during each drop." } ]
            | found -> found

        let phone =
            if onHotspot.IsEmpty then
                []
            else
                [ { Title = (hotspotStep onHotspot.Length).Title
                    Detail = detail splitRouter KeepPhoneInSignal onHotspot } ]

        home @ phone
