module Dataline.Worker.Core.Tests.AgreementTests

open System.Net
open System.Text.RegularExpressions
open Microsoft.FSharp.Reflection
open Xunit
open Dataline.Worker.Core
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
            LinkedAt = at "2026-12-01T00:00:00Z"
            RevokedAt = None
            CheckedInAt = None
            Calls = reports |> List.mapi (fun i report -> { Id = string i; Report = report }) } ]

let private inner (pattern: string) (html: string) =
    [ for found in Regex.Matches(html, pattern) -> decoded found.Groups.[1].Value ]

let private stepTitles = inner @"<li><div><b>(.*?)</b>"
let private paragraphs = inner @"<p>(.*?)</p>"

let private contactsIsp (title: string) = title.StartsWith "Contact the ISP"
let private waits (title: string) = title = "No need to contact the ISP yet"

let private check (drops: int) (report: CallReport) =
    let single = reportPage { report with Incidents = [ report.Incidents.Head ] }
    let overview = overviewPage (List.replicate drops { report with Incidents = [ report.Incidents.Head ] })
    let fromReport = stepTitles single
    let fromOverview = stepTitles overview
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

    let summary = paragraphs overview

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
let ``the overview says what couldn't be told`` (reason: string) (said: string) =
    let why = if reason = "vpn" then VpnOn elif reason = "noHealthyBaseline" then NoHealthyBaseline else RouterNeverAnswered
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
let ``a router drop that didn't say whether the Mac stayed connected covers both`` () =
    let html = reportPage (call [ incident RouterAtFault ])
    Assert.Contains("didn&#39;t record whether the Mac stayed connected", html)
    Assert.DoesNotContain("still connected", html)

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

[<Fact>]
let ``the join page says the Wi-Fi signal strength is shared`` () =
    Assert.Contains("how strong the Wi‑Fi signal was", decoded(LinkPages.join "n" "Scott" "code"))
