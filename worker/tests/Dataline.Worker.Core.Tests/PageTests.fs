module Dataline.Worker.Core.Tests.PageTests

open Xunit
open Dataline.Worker.Core
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Tests.Fixtures

let private page (report: CallReport) =
    ReportPage.render "nonce" clock { Name = "Sam"; Report = report }

[<Fact>]
let ``the report page gives the call's time in its own zone`` () =
    Assert.Contains("Tue Dec 29, 2:00 to 2:47 PM (New York time)", page (call []))

[<Fact>]
let ``an unknown time zone falls back to UTC`` () =
    Assert.Contains("7:00 to 7:47 PM (UTC)", page { call [] with TimeZone = "Mars/Olympus" })

[<Fact>]
let ``each drop names its own culprit when they differ`` () =
    let html = page (call [ incident WifiAtFault; incident IspAtFault ])
    Assert.Contains("<span>Wi‑Fi</span>", html)
    Assert.Contains("<span>ISP&#39;s network</span>", html)
    Assert.Contains("row drop named", html)

[<Fact>]
let ``a quiet call gives no steps`` () =
    let html = page (call [])
    Assert.Contains("No trouble on this call", html)
    Assert.DoesNotContain("What to have", html)

[<Fact>]
let ``the overview renders with no devices`` () =
    Assert.Contains("No one is sharing yet", OverviewPage.render "n" clock (at "2026-12-30T00:00:00Z") [])
