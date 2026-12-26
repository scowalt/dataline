module Dataline.Worker.Core.Tests.AgreementTests

open System.Net
open System.Text.RegularExpressions
open Microsoft.FSharp.Reflection
open Xunit
open Dataline.Worker.Core
open Dataline.Worker.Core.Meaning
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Tests.Fixtures

let private culprits =
    [ WifiAtFault
      WifiOrRouterAtFault
      RouterAtFault
      ModemOrLine(Some true)
      ModemOrLine(Some false)
      ModemOrLine None
      IspAtFault
      Undetermined(Some NoHealthyBaseline)
      Undetermined(Some RouterNeverAnswered)
      Undetermined(Some IspEdgeUnknown)
      Undetermined(Some VpnOn)
      Undetermined(Some NotEnoughEvidence)
      Undetermined(Some PhoneHotspot)
      Undetermined None ]

let private connections = [ Wifi; Wired; OtherConnection ]
let private lostValues = [ Some true; Some false; None ]

let private decoded (html: string) : string =
    WebUtility.HtmlDecode html |> Option.ofObj |> Option.defaultValue ""

let private reportPage (report: CallReport) =
    ReportPage.render "n" clock { Name = "Sam"; Report = report }

let private overviewPage (reports: CallReport list) =
    OverviewPage.render
        "n"
        clock
        (at "2026-12-30T00:00:00Z")
        [ { Name = "Sam"
            Contact =
              { LinkedAt = at "2026-12-01T00:00:00Z"
                RevokedAt = None
                CheckedInAt = None
                ReportReceivedAt = None }
            Calls = reports |> List.mapi (fun i report -> { Id = string i; Report = report }) } ]

let private inner (pattern: string) (html: string) =
    [ for found in Regex.Matches(html, pattern) -> decoded found.Groups.[1].Value ]

let private stepTitles = inner @"<li><div><b>(.*?)</b>"
let private paragraphs = inner @"<p>(.*?)</p>"

let private singular (line: string) =
    line.Replace("for these drops", "for this drop").Replace("these drops say", "this drop says")

let private onPhone = "Nothing to fix at home for this drop"

let private contactsIsp (title: string) = title.StartsWith "Contact the ISP"
let private waits (title: string) = title = "No need to contact the ISP yet"

let private check (drops: int) (report: CallReport) =
    let single = reportPage { report with Incidents = [ report.Incidents.Head ] }
    let overview = overviewPage (List.replicate drops { report with Incidents = [ report.Incidents.Head ] })
    let fromReport = stepTitles single
    let fromOverview = stepTitles overview |> List.map singular
    let context = $"{drops} of {report.Incidents.Head.Culprit}, {report.Connection}, lost {report.Incidents.Head.LinkLost}"
    let reportAsksIsp = fromReport |> List.contains "If it keeps dropping, contact the ISP"

    Assert.NotEmpty fromReport
    Assert.NotEmpty fromOverview

    for title in fromOverview do
        if contactsIsp title || waits title then
            Assert.True(reportAsksIsp, $"{context}: the overview says '{title}' and the report never mentions the ISP")
        else
            Assert.True(
                fromReport |> List.exists (fun step -> step.StartsWith title),
                $"{context}: the overview says '{title}', the report says {fromReport}"
            )

    let first = fromReport.Head

    Assert.True(
        fromOverview |> List.exists (fun title -> first.StartsWith title)
        || (reportAsksIsp && fromOverview |> List.exists (fun title -> contactsIsp title || waits title)),
        $"{context}: the report starts with '{first}', the overview says {fromOverview}"
    )

    Assert.True(
        (drops >= 3 && reportAsksIsp) = (fromOverview |> List.exists contactsIsp),
        $"{context}: the overview says {fromOverview}, the report says {fromReport}"
    )

    let summary = paragraphs overview |> List.map singular

    if reportAsksIsp || single.Contains "cause isn&#39;t clear" then
        Assert.DoesNotContain("Nothing so far points past the router.", summary)

    if single.Contains "cause isn&#39;t clear" then
        let why =
            summary
            |> List.map (fun line -> Regex.Replace(line, @"^\d+ drops?: ", ""))
            |> List.filter (fun line -> paragraphs single |> List.exists (fun said -> said.StartsWith line))

        Assert.True(not why.IsEmpty, $"{context}: the overview's {summary} doesn't give the report's reason")

[<Fact>]
let ``the lists here cover every culprit, reason and connection`` () =
    let cases (kind: System.Type) = FSharpType.GetUnionCases(kind).Length
    let tags (values: 'a list) =
        values
        |> List.map (fun value -> (fst (FSharpValue.GetUnionFields(value, typeof<'a>))).Tag)
        |> List.distinct
        |> List.length

    Assert.Equal(cases typeof<Culprit>, tags culprits)
    Assert.Equal(cases typeof<Connection>, tags connections)

    let reasons =
        culprits
        |> List.choose (fun culprit ->
            match culprit with
            | Undetermined(Some reason) -> Some reason
            | _ -> None)

    Assert.Equal(cases typeof<UnclearReason>, tags reasons)

[<Fact>]
let ``the overview's advice agrees with the report's for every culprit, reason, link and linkLost`` () =
    for culprit in culprits do
        for connection in connections do
            for lost in lostValues do
                for severity in [ Outage; Degraded ] do
                    let drop =
                        { incident culprit with
                            LinkLost = lost
                            Severity = severity }

                    let report = { call [ drop ] with Connection = connection }

                    for drops in [ 1; 2; 3 ] do
                        check drops report

let private aboveMeasurements (html: string) = html.Substring(0, html.IndexOf "<details")

let private restarts = "Check the router&#39;s power and whether it restarted"
let private cableFirst = "Check the cable between the Mac and the router"
let private tellApart =
    [ "Restart the router once"
      "Move closer to the router for calls"
      "If it keeps happening, try a call with a cable to the router" ]

[<Fact>]
let ``router and wifiOrRouter follow the drop's link on every link`` () =
    for culprit in [ RouterAtFault; WifiOrRouterAtFault ] do
        for callLink in connections do
            for own in None :: List.map Some connections do
                for lost in lostValues do
                    for severity in [ Outage; Degraded ] do
                        let drop =
                            { incident culprit with
                                Link = own
                                LinkLost = lost
                                Severity = severity }

                        let report = { call [ drop ] with Connection = callLink }

                        for drops in [ 1; 2; 3 ] do
                            check drops report

                        let link = defaultArg own callLink
                        let context = $"{culprit}, call {callLink}, drop {own}, lost {lost}, {severity}"
                        let html = reportPage report
                        let pages = [ aboveMeasurements html; overviewPage [ report ] ]
                        let first = (stepTitles html).Head

                        let blame, step =
                            match culprit, link with
                            | WifiOrRouterAtFault, _ -> "Wi‑Fi or router", tellApart.Head
                            | _, Wired when lost <> Some false -> "Cable or router", cableFirst
                            | _, Wifi -> "Router", restarts + " at 2:14 PM"
                            | _ -> "Router", "Restart the router once"

                        Assert.True((decoded step = first), $"{context}: the report starts with '{first}'")
                        Assert.True((meaningOf callLink drop |> fun meaning -> label meaning.Blame) = blame, context)
                        Assert.Contains($"<span>{blame}</span>", overviewPage [ report ])

                        if culprit = RouterAtFault then
                            for page in pages do
                                let said = decoded page

                                if link <> Wired then
                                    Assert.False(said.Contains("cable", System.StringComparison.OrdinalIgnoreCase), $"{context}: mentions a cable")

                                if link = OtherConnection then
                                    Assert.False(said.Contains "Wi‑Fi network", context)
                                    Assert.False(said.Contains "by Wi‑Fi", context)
                        else
                            Assert.Equal<string list>(tellApart, stepTitles html)
                            Assert.Equal<string list>([ tellApart.Head ], stepTitles (overviewPage [ report ]) |> List.filter (waits >> not))
                            Assert.Contains("Many MacBooks need an adapter", html)
                            Assert.False((decoded pages.Head).Contains "router restarts", context)
                            Assert.False((stepTitles html |> List.exists (fun title -> title.Contains "restarted")), context)

[<Fact>]
let ``a router drop on a cable and a Wi-Fi or router drop share one restart step on the overview`` () =
    let wired = { call [ { incident RouterAtFault with LinkLost = Some false } ] with Connection = Wired }
    let either = call [ incident WifiOrRouterAtFault ]
    let overview = overviewPage [ wired; either ]
    Assert.Equal<string list>([ "Restart the router once" ], stepTitles overview)
    Assert.Contains("<span>1 drop was the router and 1 was the Wi‑Fi or the router.</span>", decoded overview)

    let repeated = decoded (overviewPage [ wired; wired; either; either ])

    Assert.Contains(
        "<span>2 drops were the router and 2 were the Wi‑Fi or the router, so replace the router if it keeps dropping.</span>",
        repeated
    )

[<Fact>]
let ``a five-minute Wi-Fi or router loss isn't called brief, whatever the signal did`` () =
    for signal in [ -52.0; -81.0 ] do
        let drop =
            { incident WifiOrRouterAtFault with
                LinkLost = Some true
                EndedAt = Some(at "2026-12-29T19:19:08Z")
                During = Some { WifiSignalDBm = Some signal; Legs = [] } }

        let html = decoded (reportPage (call [ drop ]))
        Assert.Contains("<span>5 min 0 s</span>", html)

        Assert.Equal<string>(
            "The Mac lost its Wi‑Fi connection, and dataline couldn't tell whether the Wi‑Fi or the router was at fault.",
            (paragraphs html |> List.find (fun line -> line.StartsWith "The Mac"))
        )

[<Fact>]
let ``a lost cable and another router drop list restarting the router once`` () =
    let cableDrop =
        { incident RouterAtFault with
            Link = Some Wired
            LinkLost = Some true }

    let others =
        [ incident WifiOrRouterAtFault
          { incident RouterAtFault with
              Link = Some Wired
              LinkLost = Some false } ]

    for other in others do
        for drops in [ [ cableDrop; other ]; [ other; cableDrop ] ] do
            let titles = stepTitles (reportPage (call drops))
            let restarts = titles |> List.filter (fun title -> title.Contains "estart the router")
            Assert.Equal<string list>([ "Restart the router once" ], restarts)
            Assert.Contains("Check the cable between the Mac and the router", titles)

    Assert.Contains("If it still drops, restart the router", stepTitles (reportPage (call [ cableDrop ])))

[<Theory>]
[<InlineData("yes")>]
[<InlineData("no")>]
[<InlineData("unknown")>]
let ``a router drop on Wi-Fi says the network disappeared, whatever linkLost says`` (lost: string) =
    let value = if lost = "yes" then Some true elif lost = "no" then Some false else None
    let report = call [ { incident RouterAtFault with LinkLost = value } ]
    let html = reportPage report

    Assert.Contains(
        "The Wi‑Fi network disappeared while the signal was good and stayed gone, which happens when a router restarts or loses power.",
        decoded html
    )

    Assert.DoesNotContain("still connected", html)

    Assert.Equal<string list>(
        [ "Check the router's power and whether it restarted at 2:14 PM"; "If it keeps restarting, replace it" ],
        stepTitles html
    )

    Assert.Contains("If the ISP supplied it, ask them for a new one.", html)
    Assert.Contains("<span>Router</span>", overviewPage [ report ])

[<Fact>]
let ``unclear drops with different reasons each say which drop they explain`` () =
    let first = incident (Undetermined(Some NoHealthyBaseline))

    let second =
        { incident (Undetermined(Some NotEnoughEvidence)) with
            StartedAt = at "2026-12-29T19:29:08Z"
            EndedAt = Some(at "2026-12-29T19:30:00Z") }

    let html = decoded (reportPage (call [ first; second ]))
    let parts = html.Substring(0, html.IndexOf "<h2>What to have").Split "<h2>"
    Assert.Equal(3, parts.Length)
    Assert.StartsWith("Cause not clear at 2:14 PM</h2><p>The call started with the connection already down", parts.[1])
    Assert.StartsWith("Cause not clear at 2:29 PM</h2><p>The connection worked earlier in the call", parts.[2])

[<Fact>]
let ``a drop's explanation never says the internet answered`` () =
    let answering =
        [ for leg in [ RouterLeg; HomeBoxLeg; IspEdgeLeg; InternetLeg ] -> stat leg (Some 20.0) (Some 0.0) ]

    for culprit in culprits do
        for severity in [ Outage; Degraded ] do
            let drop =
                { incident culprit with
                    Severity = severity
                    During = Some { WifiSignalDBm = Some -52.0; Legs = answering } }

            let said = paragraphs (reportPage (call [ drop ]))
            Assert.DoesNotContain(said, fun line -> line.Contains "internet answered")
            Assert.DoesNotContain(said, fun line -> line.Contains "the internet and")

[<Fact>]
let ``All measurements shows each drop's own connection`` () =
    let drops =
        [ { incident (ModemOrLine None) with Link = Some Wired }
          { incident (ModemOrLine None) with Link = Some Wifi } ]

    let html = reportPage { call drops with Connection = Wired }
    let measurements = html.Substring(html.IndexOf "<details")

    Assert.Equal<string list>(
        [ "Cable"; "Wi‑Fi" ],
        inner @"<th>Connection</th><td>(.*?)</td>" measurements
    )

    let quiet = reportPage { call [] with Connection = Wired }
    Assert.Equal<string list>([ "Cable" ], inner @"<th>Connection</th><td>(.*?)</td>" quiet)

[<Fact>]
let ``a drop's own link decides every sentence, label and step about it`` () =
    for culprit in culprits do
        for lost in lostValues do
            for severity in [ Outage; Degraded ] do
                let drop =
                    { incident culprit with
                        LinkLost = lost
                        Severity = severity }

                for own in connections do
                    let alone = { call [ drop ] with Connection = own }

                    for callLink in connections do
                        let carried = { call [ { drop with Link = Some own } ] with Connection = callLink }
                        Assert.Equal(reportPage alone, reportPage carried)
                        Assert.Equal(overviewPage [ alone ], overviewPage [ carried ])

let private sections = inner @"(<p>(?:(?!</p>).)*</p><div class=""chain"">.*?</small></div></div>)"

[<Fact>]
let ``a call whose drops have different links agrees with each drop alone and with the overview`` () =
    let drops =
        [ for culprit in culprits do
              let values =
                  match culprit with
                  | RouterAtFault
                  | WifiOrRouterAtFault -> lostValues
                  | _ -> [ None ]

              for lost in values do
                  for link in connections ->
                      { incident culprit with
                          Link = Some link
                          LinkLost = lost } ]

    for first in drops do
        for other in drops |> List.filter (fun drop -> drop.Link <> first.Link) do
            let second =
                { other with
                    StartedAt = at "2026-12-29T19:30:00Z"
                    EndedAt = Some(at "2026-12-29T19:31:00Z") }

            let both = { call [ first; second ] with Connection = Wired }
            let html = reportPage both
            let fromReport = stepTitles html
            let fromOverview = stepTitles (overviewPage [ both ])
            let context = $"{first.Culprit} {first.Link} {first.LinkLost} then {second.Culprit} {second.Link} {second.LinkLost}"

            Assert.Equal<string list>(List.distinct fromOverview, fromOverview)

            for title in fromOverview do
                if contactsIsp title || waits title then
                    Assert.Contains("If it keeps dropping, contact the ISP", fromReport)
                else
                    Assert.True(
                        fromReport |> List.exists (fun step -> step.StartsWith title),
                        $"{context}: the overview says '{title}', the report says {fromReport}"
                    )

            if fromReport |> List.contains "If it keeps dropping, contact the ISP" then
                Assert.Equal(
                    "If it keeps dropping, contact the ISP",
                    fromReport |> List.filter ((<>) onPhone) |> List.last
                )

            let meaning (drop: Incident) = meaningOf Wired drop

            if (meaning first).Blame <> (meaning second).Blame || first.Link <> second.Link then
                for drop in [ first; second ] do
                    let alone = reportPage { both with Incidents = [ drop ] }

                    for section in sections alone do
                        Assert.True(
                            (sections html |> List.contains section),
                            $"{context}: the call doesn't say what {drop.Culprit} alone says: {section}"
                        )

[<Fact>]
let ``a call that moves from a cable to Wi-Fi talks about Wi-Fi for the Wi-Fi drop`` () =
    let weak =
        { incident WifiAtFault with
            Link = Some Wifi
            During = Some { WifiSignalDBm = Some -81.0; Legs = [] } }

    let html = decoded (reportPage { call [ weak ] with Connection = Wired })
    Assert.Contains("on the Wi‑Fi. The signal was weak, -81 dBm", html)
    Assert.Contains("<small>Weak Wi‑Fi</small>", html)
    Assert.DoesNotContain("<small>Cable</small>", html)

[<Fact>]
let ``a router drop on a cable says cable when the call started on Wi-Fi`` () =
    let drop =
        { incident RouterAtFault with
            Link = Some Wired
            LinkLost = Some false }

    let html = decoded (reportPage (call [ drop ]))
    Assert.Contains("still connected by cable", html)
    Assert.Contains("<small>Cable</small>", html)
    Assert.DoesNotContain("by Wi‑Fi", html)

[<Fact>]
let ``the same culprit on two links gets a part for each`` () =
    let drops =
        [ { incident (ModemOrLine None) with Link = Some Wired }
          { incident (ModemOrLine None) with Link = Some Wifi } ]

    let html = decoded (reportPage (call drops))
    Assert.Contains("The cable and router kept working during the drop.", html)
    Assert.Contains("The Wi‑Fi and router kept working during the drop.", html)

let private chainNodes (html: string) =
    [ for found in Regex.Matches(html, @"<div class=""node (\w+)[^""]*"">.*?<small>(.*?)</small>") ->
          found.Groups.[2].Value, found.Groups.[1].Value ]

let private unclearDrop (severity: Severity) (legs: LegStat list) =
    { incident (Undetermined(Some VpnOn)) with
        Severity = severity
        During = Some { WifiSignalDBm = Some -52.0; Legs = legs } }

[<Fact>]
let ``a slow unclear drop says which parts were slow and marks the internet`` () =
    let slow =
        unclearDrop
            Degraded
            [ stat RouterLeg (Some 90.0) (Some 12.0)
              stat HomeBoxLeg (Some 6.0) (Some 0.0)
              stat IspEdgeLeg (Some 410.0) (Some 0.0)
              stat InternetLeg (Some 436.0) (Some 12.0) ]

    Assert.Equal<(string * string) list>(
        [ "Strong Wi‑Fi", "fine"; "Slow", "unsure"; "Answered", "fine"; "Slow", "unsure"; "Slow", "broken" ],
        chainNodes (decoded (reportPage (call [ slow ])))
    )

[<Theory>]
[<InlineData(true, "Slow")>]
[<InlineData(false, "Failing")>]
let ``an unclear drop where every part replied still marks the internet`` (degraded: bool) (said: string) =
    let fine =
        unclearDrop
            (if degraded then Degraded else Outage)
            [ for leg in [ RouterLeg; HomeBoxLeg; IspEdgeLeg; InternetLeg ] -> stat leg (Some 20.0) (Some 0.0) ]

    Assert.Equal((said, "broken"), List.last (chainNodes (decoded (reportPage (call [ fine ])))))

[<Fact>]
let ``in a mixed call the things to check at home come before contacting the ISP`` () =
    let titles =
        stepTitles (reportPage (call [ incident (Undetermined(Some IspEdgeUnknown)); incident (ModemOrLine None) ]))

    Assert.Equal<string list>(
        [ "Check the cable into the modem"
          "Restart the modem once"
          "If it keeps dropping, contact the ISP" ],
        titles
    )

[<Fact>]
let ``four calls with an unknown ISP edge lead to the ISP`` () =
    let report = call [ incident (Undetermined(Some IspEdgeUnknown)) ]
    let overview = overviewPage (List.replicate 4 report)
    Assert.DoesNotContain("points past the router", overview)
    Assert.Contains("Enough to ask the ISP to look into it.", overview)
    Assert.Contains("can&#39;t be told apart", overview)
    Assert.Contains("Contact the ISP and ask for a line check", stepTitles overview)

[<Fact>]
let ``unknown ISP edge drops count with the modem and ISP ones`` () =
    let reports =
        [ ModemOrLine None; IspAtFault; Undetermined(Some IspEdgeUnknown) ]
        |> List.map (fun culprit -> call [ incident culprit ])

    Assert.DoesNotContain(stepTitles (overviewPage (List.truncate 2 reports)), contactsIsp)
    let overview = overviewPage reports
    Assert.Contains(stepTitles overview, contactsIsp)
    Assert.Contains("1 on the modem or line, 1 in the ISP&#39;s network, 1 at a place dataline couldn&#39;t tell", overview)

[<Fact>]
let ``two calls behind a VPN lead to turning it off`` () =
    let overview = overviewPage (List.replicate 2 (call [ incident (Undetermined(Some VpnOn)) ]))
    Assert.DoesNotContain("points past the router", overview)
    Assert.DoesNotContain("Nothing to change yet", overview)
    Assert.Contains("2 drops: A VPN hid the path", overview)
    Assert.Contains("Turn the VPN off for the next call", stepTitles overview)

[<Theory>]
[<InlineData("noHealthyBaseline", "already down")>]
[<InlineData("routerNeverAnswered", "its silence says nothing")>]
[<InlineData("notEnoughEvidence", "too short or the signs too mixed")>]
let ``the overview says what couldn't be told`` (reason: string) (said: string) =
    let why =
        match reason with
        | "noHealthyBaseline" -> NoHealthyBaseline
        | "routerNeverAnswered" -> RouterNeverAnswered
        | _ -> NotEnoughEvidence

    let overview = overviewPage (List.replicate 3 (call [ incident (Undetermined(Some why)) ]))
    Assert.Contains(said, overview)
    Assert.DoesNotContain("points past the router", overview)

[<Fact>]
let ``a mixed call keeps the VPN step`` () =
    let html = reportPage (call [ incident WifiAtFault; incident (Undetermined(Some VpnOn)) ])
    Assert.Contains("Turn the VPN off for the next call", stepTitles html)

let private cable (lost: bool option) =
    { call [ { incident RouterAtFault with LinkLost = lost } ] with
        Connection = Wired }

[<Theory>]
[<InlineData("lost", "lost its network connection altogether", "Check the cable between the Mac and the router")>]
[<InlineData("unknown", "it could be the cable, its plugs or the router", "Check the cable between the Mac and the router")>]
[<InlineData("kept", "was still connected by cable, but the router stopped answering", "Restart the router once")>]
let ``a router drop on a cable follows whether the Mac lost it`` (lost: string) (said: string) (first: string) =
    let report = cable (if lost = "lost" then Some true elif lost = "kept" then Some false else None)
    let html = reportPage report
    Assert.Contains(said, decoded html)
    Assert.Equal(first, (stepTitles html).Head)
    Assert.Equal(first, (stepTitles (overviewPage [ report ])).Head)

    if lost <> "kept" then
        Assert.DoesNotContain("still connected", html)
        Assert.Contains("Sam&#39;s cable or router cut out once", html)
        Assert.Contains("Cable or router", overviewPage [ report ])

[<Fact>]
let ``a Wi-Fi or router drop on a kept connection doesn't say it was lost`` () =
    let report = call [ { incident WifiOrRouterAtFault with LinkLost = Some false } ]
    let html = reportPage report
    Assert.Contains("stayed connected to Wi‑Fi", decoded html)
    Assert.DoesNotContain("lost its Wi‑Fi", decoded html)
    Assert.DoesNotContain("restarted", html)
    Assert.DoesNotContain("lost", decoded(overviewPage [ report ]))

[<Fact>]
let ``another kind of link isn't called Wi-Fi`` () =
    for culprit in [ RouterAtFault; ModemOrLine(Some true); IspAtFault ] do
        let drop = { incident culprit with LinkLost = Some false }
        let html = reportPage { call [ drop ] with Connection = OtherConnection }
        Assert.DoesNotContain("by Wi‑Fi", decoded html)
        Assert.DoesNotContain("The Wi‑Fi", decoded html)
        Assert.DoesNotContain("Strong Wi‑Fi", decoded html)
        Assert.Contains("<small>Connected</small>", html)

let private statuses (html: string) = inner @"<small>(.*?)</small>" html

[<Fact>]
let ``a part that answered slowly is shown as slow`` () =
    let slow =
        { incident WifiAtFault with
            Severity = Degraded
            During =
                Some
                    { WifiSignalDBm = Some -80.0
                      Legs =
                        [ stat RouterLeg (Some 90.0) (Some 12.0)
                          stat HomeBoxLeg (Some 210.0) (Some 12.0)
                          stat IspEdgeLeg (Some 410.0) (Some 12.0)
                          stat InternetLeg (Some 436.0) (Some 12.0) ] } }

    Assert.Equal<string list>([ "Weak Wi‑Fi"; "Slow"; "Slow"; "Slow"; "Slow" ], statuses (reportPage (call [ slow ])))

    let router = reportPage (call [ { slow with Culprit = RouterAtFault } ])
    Assert.DoesNotContain("Not reached", statuses router)

    let silent = { incident WifiAtFault with During = None }
    Assert.Contains("Not reached", statuses (reportPage (call [ silent ])))

let private hotspot = incident (Undetermined(Some PhoneHotspot))

[<Fact>]
let ``hotspot drops never count towards contacting the ISP`` () =
    let phone = call [ hotspot ]
    let report = reportPage (call [ hotspot; hotspot; hotspot; hotspot ])
    Assert.Equal<string list>([ "Nothing to fix at home for these drops" ], stepTitles report)
    Assert.DoesNotContain("contact the ISP", report)
    Assert.Contains("so these drops say nothing about the home's internet.", decoded report)

    let many = overviewPage (List.replicate 10 phone)
    Assert.Equal<string list>([ "Nothing to fix at home for these drops" ], stepTitles many)
    Assert.DoesNotContain("ISP to", many)
    Assert.DoesNotContain("points past", many)
    Assert.Contains("10 drops: The Mac was on a phone's hotspot, so these drops say nothing", decoded many)
    Assert.Contains("Cause not clear", many)

    let modem = call [ incident (ModemOrLine None) ]
    let two = overviewPage (List.replicate 2 modem @ List.replicate 5 phone)
    Assert.DoesNotContain(stepTitles two, contactsIsp)
    let three = overviewPage (List.replicate 3 modem @ List.replicate 5 phone)
    Assert.Contains(stepTitles three, contactsIsp)
    Assert.Contains("3 drops with times, all past a working router", three)

[<Fact>]
let ``a hotspot drop says nothing about the home's parts`` () =
    let html = reportPage (call [ hotspot ])
    Assert.DoesNotContain("class=\"chain\"", html)

    Assert.Equal<string>(
        "The Mac was on a phone's hotspot, so this drop says nothing about the home's internet.",
        decoded (List.head (paragraphs html |> List.filter (fun line -> line.StartsWith "The Mac")))
    )

    Assert.Equal<string list>([ onPhone ], stepTitles html)
    Assert.Contains("Keep the phone where its signal is good.", html)

[<Fact>]
let ``a home drop in the same call keeps its own cause, with its steps first`` () =
    let later =
        { hotspot with
            StartedAt = at "2026-12-29T19:30:00Z"
            EndedAt = Some(at "2026-12-29T19:31:00Z") }

    for culprit in culprits |> List.filter ((<>) hotspot.Culprit) do
        let home = incident culprit
        let alone = reportPage (call [ home ])

        for drops in [ [ home; later ]; [ later; home ] ] do
            let mixed = call drops
            let html = reportPage mixed
            Assert.Equal<string list>(stepTitles alone @ [ onPhone ], stepTitles html)

            for section in sections alone do
                Assert.Contains(section, sections html)

            let fromOverview = stepTitles (overviewPage [ mixed ])
            Assert.Equal(onPhone, List.last fromOverview)
            Assert.Equal<string list>(stepTitles (overviewPage [ call [ home ] ]), fromOverview |> List.filter ((<>) onPhone))

let private bars (html: string) =
    [ for found in Regex.Matches(html, @"<span>([^<]*)</span><svg class=""bar"".*?</svg><span class=""n"">(\d+)</span>") ->
          decoded found.Groups.[1].Value, int found.Groups.[2].Value ]
    |> Map.ofList

let private details = inner @"<li><div><b>.*?</b><span>(.*?)</span>"

let private counted =
    [ "Router", @"(\d+) drops? (?:on a cable |on Wi‑Fi |not on Wi‑Fi |on another kind of connection )?(?:was|were) the router"
      "Router", @"Wi‑Fi network disappeared on (\d+) drops"
      "Wi‑Fi or router", @"(\d+) (?:drops )?(?:was|were) the Wi‑Fi or the router"
      "Wi‑Fi", @"(\d+) drops were on the Wi‑Fi"
      "Cable or router", @"(\d+) drops were the cable or the router"
      "Modem or ISP line", @"(\d+) (?:drops were the modem or the ISP's line|on the modem or line)"
      "ISP's network", @"(\d+) (?:drops were )?in the ISP's network" ]

[<Fact>]
let ``router drops split over two steps say which drops each step means`` () =
    let cabled =
        { incident RouterAtFault with
            Link = Some Wired
            LinkLost = Some false }

    let html = decoded (overviewPage [ call [ cabled; incident WifiOrRouterAtFault; incident RouterAtFault ] ])
    Assert.Contains("<h1>2 of Sam's 3 drops were the router</h1>", html)
    Assert.Contains("<span>1 drop on a cable was the router and 1 was the Wi‑Fi or the router.</span>", html)
    Assert.Contains("<span>1 drop on Wi‑Fi was the router, on Dec 29, when the network disappeared.</span>", html)

[<Fact>]
let ``every counted detail on the overview agrees with the headline and the bars`` () =
    let drop (culprit: Culprit) (link: Connection) (lost: bool option) =
        { incident culprit with
            Link = Some link
            LinkLost = lost }

    let kinds =
        [ drop RouterAtFault Wifi (Some true)
          drop RouterAtFault Wired (Some false)
          drop RouterAtFault OtherConnection None
          drop RouterAtFault Wired (Some true)
          drop WifiOrRouterAtFault Wifi (Some true)
          drop WifiAtFault Wifi None
          drop (ModemOrLine None) Wired None
          drop IspAtFault Wired None
          drop (Undetermined(Some PhoneHotspot)) Wifi None ]

    let rec picks (size: int) (from: Incident list) : Incident list list =
        match size, from with
        | 0, _ -> [ [] ]
        | _, [] -> []
        | _, head :: tail -> (picks (size - 1) from |> List.map (fun rest -> head :: rest)) @ picks size tail

    for size in [ 1; 2; 3; 4 ] do
        for drops in picks size kinds do
            let html = overviewPage [ call drops ]
            let tally = bars html
            let said = details html
            let seen = drops |> List.map (fun d -> d.Culprit, d.Link, d.LinkLost)
            let context = $"{seen}: {said}"
            let bar (cause: string) = tally |> Map.tryFind cause |> Option.defaultValue 0

            let claims =
                [ for line in said do
                      for cause, pattern in counted do
                          for found in Regex.Matches(line, pattern) -> cause, int found.Groups.[1].Value, line ]

            for cause, lines in claims |> List.groupBy (fun (cause, _, _) -> cause) do
                let numbers = lines |> List.map (fun (_, n, _) -> n)
                let shown = bar cause
                let totals = if cause = "Router" then [ List.sum numbers ] else numbers

                for total in totals do
                    Assert.True((total = shown), $"{context}: the details count {total} for {cause}, the bar {shown}")

            if said |> List.exists (fun line -> line.Contains "the router drop on" || line.Contains "network disappeared on Dec") then
                let routers = bar "Router"
                Assert.True((routers = 1), $"{context}: speaks of one router drop, the bar has {routers}")

            let headline = inner @"<h1>(.*?)</h1>" html |> List.head
            let most = Regex.Match(headline, @"^(?:All )?(\d+) (?:of .*? )?drops were the router$")

            if most.Success then
                Assert.Equal(int most.Groups.[1].Value, bar "Router")

let private setupPage =
    SetupPage.render
        "n"
        { SharingWith = "Scott"
          Code = "code"
          PageUrl = "https://dataline.example/join/code"
          CanDownload = false }

[<Fact>]
let ``the join page names a phone's hotspot among what is shared`` () =
    Assert.Contains("whether you used Wi‑Fi, a cable or a phone's hotspot,", decoded setupPage)

[<Fact>]
let ``the join page says a deleted report can be kept 30 more days`` () =
    Assert.Contains(
        "Cloudflare's recovery copy can keep a deleted report for up to 30 more days, which only Scott can restore.",
        decoded setupPage
    )

[<Fact>]
let ``the join page says the Wi-Fi signal strength is shared`` () =
    Assert.Contains("how strong the Wi‑Fi signal was", decoded setupPage)
