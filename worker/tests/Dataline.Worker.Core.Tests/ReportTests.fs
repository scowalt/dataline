module Dataline.Worker.Core.Tests.ReportTests

open Xunit
open Dataline.Worker.Core
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Tests.Fixtures

let private parsed (body: string) =
    match parse body with
    | Ok report -> report
    | Error path -> failwith path

[<Fact>]
let ``the contract's example body parses`` () =
    let report = parsed contractBody
    Assert.Equal(Wifi, report.Connection)
    Assert.Equal(ModemOrLine(Some true), report.Incidents.Head.Culprit)
    Assert.Equal(93.0, report.Incidents.Head.EndedAt.Value - report.Incidents.Head.StartedAt)

[<Fact>]
let ``a stored report reads back as it was parsed`` () =
    let report = parsed contractBody
    Assert.Equal(report, parsed (serialize report))

[<Fact>]
let ``unknown fields are not kept`` () =
    let body = contractBody.Replace("\"vpn\": false,", "\"vpn\": false, \"ssid\": \"HomeNet\",")
    Assert.DoesNotContain("HomeNet", serialize (parsed body))

[<Theory>]
[<InlineData("\"schemaVersion\": 1,", "\"schemaVersion\": 2,", "schemaVersion")>]
[<InlineData("\"link\": \"wifi\"", "\"link\": \"satellite\"", "link")>]
[<InlineData("\"vpn\": false", "\"vpn\": \"no\"", "vpn")>]
[<InlineData("\"linkLost\": false", "\"linkLost\": \"no\"", "incidents[0].linkLost")>]
[<InlineData("\"kind\": \"outage\"", "\"kind\": \"blip\"", "incidents[0].kind")>]
[<InlineData("\"kind\": \"modemOrLine\"", "\"kind\": \"gremlins\"", "incidents[0].culprit.kind")>]
[<InlineData("\"startedAt\": \"2026-12-29T19:00:00Z\"", "\"startedAt\": \"yesterday\"", "startedAt")>]
[<InlineData("\"startedAt\": \"2026-12-29T19:00:00Z\"", "\"startedAt\": \"2026-02-30T19:00:00Z\"", "startedAt")>]
[<InlineData("[-30, -52, 4, 6, 11, 18]", "[-30, -52]", "incidents[0].series[0]")>]
[<InlineData("\"timeZone\": \"America/New_York\"", "\"timeZone\": \"<script>\"", "timeZone")>]
[<InlineData("\"appVersion\": \"0.2.0\",", "", "appVersion")>]
let ``a body that doesn't fit names the field`` (from: string) (into: string) (path: string) =
    Assert.Equal(Error path, parse (contractBody.Replace(from, into)))

[<Fact>]
let ``a series longer than 180 rows is refused`` () =
    let rows count = System.String.Join(",", Array.create count "[0,null,null,null,null,null]")
    let body count = contractBody.Replace("[[-30, -52, 4, 6, 11, 18]]", $"[{rows count}]")
    Assert.True(Result.isOk (parse (body 180)))
    Assert.Equal(Error "incidents[0].series", parse (body 181))

[<Fact>]
let ``open calls and missing measurements are allowed`` () =
    let body =
        """{"schemaVersion":1,"app":"zoom","appVersion":"1","startedAt":"2026-12-29T14:00:00.250-05:00","endedAt":null,
            "timeZone":"America/New_York","link":"wired","vpn":true,"provider":null,"legs":[],
            "incidents":[{"startedAt":"2026-12-29T19:00:05Z","endedAt":null,"kind":"degraded",
                          "culprit":{"kind":"undetermined","reason":"vpn"},"during":null,"after":null}]}"""

    let report = parsed body
    Assert.Equal(None, report.EndedAt)
    Assert.Equal(Time.parse "2026-12-29T19:00:00Z", Some report.StartedAt)
    Assert.Equal(Undetermined(Some VpnOn), report.Incidents.Head.Culprit)

[<Theory>]
[<InlineData("noHealthyBaseline")>]
[<InlineData("routerNeverAnswered")>]
[<InlineData("ispEdgeUnknown")>]
[<InlineData("vpn")>]
[<InlineData("notEnoughEvidence")>]
[<InlineData("phoneHotspot")>]
let ``each undetermined reason parses and is kept`` (reason: string) =
    let body =
        contractBody.Replace(
            "\"kind\": \"modemOrLine\", \"homeBoxAnswered\": true, \"reason\": null",
            $"\"kind\": \"undetermined\", \"reason\": \"{reason}\""
        )

    let report = parsed body
    Assert.NotEqual(Undetermined None, report.Incidents.Head.Culprit)
    Assert.Contains($"\"reason\":\"{reason}\"", serialize report)

[<Theory>]
[<InlineData("ambiguous")>]
[<InlineData("noBaseline")>]
let ``a reason outside the contract is refused`` (reason: string) =
    let body = contractBody.Replace("\"reason\": null", $"\"reason\": \"{reason}\"")
    let undetermined = body.Replace("\"kind\": \"modemOrLine\"", "\"kind\": \"undetermined\"")
    Assert.Equal(Error "incidents[0].culprit.reason", parse undetermined)

[<Fact>]
let ``a wifiOrRouter culprit parses and is kept`` () =
    let report = parsed (contractBody.Replace("\"kind\": \"modemOrLine\"", "\"kind\": \"wifiOrRouter\""))
    Assert.Equal(WifiOrRouterAtFault, report.Incidents.Head.Culprit)
    Assert.Equal(report, parsed (serialize report))

[<Theory>]
[<InlineData("\"linkLost\": true", "true")>]
[<InlineData("\"linkLost\": false", "false")>]
[<InlineData("\"linkLost\": null", "null")>]
[<InlineData("\"other\": 1", "null")>]
let ``linkLost is kept, and absent means unknown`` (field: string) (stored: string) =
    let report = parsed (contractBody.Replace("\"linkLost\": false", field))
    Assert.Contains($"\"linkLost\":{stored}", serialize report)
    Assert.Equal(report, parsed (serialize report))

[<Theory>]
[<InlineData("\"link\": \"wired\", ", "wired")>]
[<InlineData("\"link\": \"other\", ", "other")>]
[<InlineData("\"link\": null, ", "null")>]
[<InlineData("", "null")>]
let ``a drop's link is kept, and absent means unknown`` (field: string) (stored: string) =
    let report = parsed (contractBody.Replace("\"kind\": \"outage\",", field + "\"kind\": \"outage\","))
    let value = if stored = "null" then "null" else $"\"{stored}\""
    Assert.Contains($"\"link\":{value},\"linkLost\"", serialize report)
    Assert.Equal(report, parsed (serialize report))

[<Fact>]
let ``a drop's link outside the contract is refused`` () =
    let body = contractBody.Replace("\"kind\": \"outage\",", "\"link\": \"satellite\", \"kind\": \"outage\",")
    Assert.Equal(Error "incidents[0].link", parse body)

[<Theory>]
[<InlineData("2100-12-31T23:59:59-18:00")>]
[<InlineData("2000-01-01T00:00:00+05:00")>]
[<InlineData("2101-01-01T00:00:00Z")>]
[<InlineData("1999-12-31T23:59:59Z")>]
let ``a time outside the range after its offset is refused`` (stamp: string) =
    let body = contractBody.Replace("\"startedAt\": \"2026-12-29T19:00:00Z\"", $"\"startedAt\": \"{stamp}\"")
    Assert.Equal(Error "startedAt", parse body)

[<Theory>]
[<InlineData("2000-01-01T00:00:00Z")>]
[<InlineData("2100-12-31T23:59:59Z")>]
[<InlineData("1999-12-31T23:00:00-05:00")>]
[<InlineData("2101-01-01T04:00:00+05:00")>]
let ``a time inside the range reads back`` (stamp: string) =
    let instant = Dataline.Worker.Core.Time.parse stamp
    Assert.Equal(instant, Dataline.Worker.Core.Time.parse (Dataline.Worker.Core.Time.iso instant.Value))
