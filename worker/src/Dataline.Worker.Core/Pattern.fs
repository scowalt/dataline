module Dataline.Worker.Core.Pattern

open Dataline.Worker.Core.Wording

type Drop = { At: Time.Instant; Blame: Blame; Day: string }

type Tally = (Blame * int) list

let ispContactThreshold = 3

let tally (drops: Drop list) : Tally =
    let counted blame =
        blame, drops |> List.filter (fun drop -> drop.Blame = blame) |> List.length

    let known = [ OnModemOrLine; OnWifi; OnWifiOrRouter; OnRouter; OnIsp ] |> List.map counted |> List.sortByDescending snd
    let unclear = counted Unclear

    if snd unclear > 0 then known @ [ unclear ] else known

let private of_ (tally: Tally) (blame: Blame) =
    tally |> List.tryFind (fst >> (=) blame) |> Option.map snd |> Option.defaultValue 0

let headline (name: string) (calls: int) (drops: Drop list) =
    let total = drops.Length

    if calls = 0 then
        $"No calls from {name} yet"
    elif total = 0 then
        $"""No drops in {name}'s {count calls "call"}"""
    elif total = 1 then
        "One drop so far"
    else
        let counts = tally drops
        let known = counts |> List.filter (fun (blame, _) -> blame <> Unclear)
        let top, most = known |> List.maxBy snd

        if most = total then
            $"All {total} of {name}'s drops were {phrase top}"
        elif most * 2 > total then
            $"{most} of {name}'s {total} drops were {phrase top}"
        elif of_ counts Unclear * 2 > total then
            $"The cause isn't clear for {of_ counts Unclear} of {name}'s {total} drops"
        else
            $"{total} drops for {name}, with no single cause"

let pastRouter (counts: Tally) =
    of_ counts OnModemOrLine + of_ counts OnIsp

let summary (drops: Drop list) =
    let counts = tally drops
    let beyond = pastRouter counts

    if drops.IsEmpty then
        "Nothing has dropped."
    elif beyond >= ispContactThreshold then
        "Enough to ask the ISP to look into it."
    elif drops.Length = 1 then
        "One drop isn't a pattern yet."
    elif beyond > 0 then
        $"Not enough yet to call the ISP. That starts at {ispContactThreshold} drops past the router."
    else
        "Nothing so far points past the router."

let private lastDay (blame: Blame) (drops: Drop list) =
    drops
    |> List.filter (fun drop -> drop.Blame = blame)
    |> List.sortByDescending (fun drop -> drop.At)
    |> List.tryHead
    |> Option.map (fun drop -> drop.Day)
    |> Option.defaultValue ""

let steps (drops: Drop list) : Step list =
    let counts = tally drops
    let beyond = pastRouter counts
    let line = of_ counts OnModemOrLine
    let isp = of_ counts OnIsp
    let wifi = of_ counts OnWifi
    let router = of_ counts OnRouter
    let either = of_ counts OnWifiOrRouter

    match drops with
    | [] -> [ { Title = "Nothing to do"; Detail = "No call has had trouble." } ]
    | [ _ ] ->
        [ { Title = "Wait for another drop"
            Detail = "One drop isn't a pattern. The report for that call has what to try." } ]
    | _ ->
        let ispStep =
            if beyond >= ispContactThreshold then
                let title =
                    if line > 0 then "Contact the ISP and ask for a line check"
                    else "Contact the ISP about outages on their side"

                [ { Title = title
                    Detail =
                        $"{beyond} drops with times, all past a working router: {line} on the modem or line, {isp} in the ISP's network." } ]
            else
                []

        let wifiStep =
            if wifi = 0 then
                []
            elif wifi = 1 then
                [ { Title = "Sit closer to the router for calls"
                    Detail = $"Only if the Wi‑Fi drop on {lastDay OnWifi drops} happens again." } ]
            else
                [ { Title = "Sit closer to the router for calls"
                    Detail = $"{wifi} drops were on the Wi‑Fi." } ]

        let routerStep =
            if router = 0 then
                []
            elif router = 1 then
                [ { Title = "Restart the router"
                    Detail = $"Only if the router drop on {lastDay OnRouter drops} happens again." } ]
            else
                [ { Title = "Restart the router, and replace it if it keeps dropping"
                    Detail = $"{router} drops were the router." } ]

        let eitherStep =
            if either = 0 then
                []
            else
                let seen =
                    if either = 1 then $"The Mac lost Wi‑Fi on {lastDay OnWifiOrRouter drops}."
                    else $"{either} drops lost Wi‑Fi with a strong signal."

                [ { Title = "Watch the router's lights at the next drop"
                    Detail = $"{seen} Lights going off mean the router. Lights staying on mean the Wi‑Fi." } ]

        let homeSteps =
            [ wifi, wifiStep; either, eitherStep; router, routerStep ]
            |> List.sortByDescending fst
            |> List.collect snd

        match ispStep @ homeSteps with
        | [] when beyond > 0 ->
            [ { Title = "No need to contact the ISP yet"
                Detail =
                    $"{beyond} of {drops.Length} drops point past the router. From the third, ask the ISP to check." } ]
        | [] ->
            [ { Title = "Nothing to change yet"
                Detail = "Open the reports for what was known during each drop." } ]
        | found -> found
