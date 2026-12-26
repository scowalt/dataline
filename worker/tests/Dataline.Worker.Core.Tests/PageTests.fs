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

[<Fact>]
let ``only active Macs quiet for more than three days get the overview warning`` () =
    let last = at "2026-12-27T12:00:00Z"
    let boundary = at "2026-12-30T12:00:00Z"
    let older = at "2026-12-25T12:00:00Z"
    let linked: Contact.History =
        { LinkedAt = last
          RevokedAt = None
          CheckedInAt = None
          ReportReceivedAt = None }

    let warning now contact =
        let html = OverviewPage.render "n" clock now [ { Name = "Mac"; Contact = contact; Calls = [] } ]
        html.Contains "Sharing may be paused"

    for contact in
        [ linked
          { linked with LinkedAt = older; CheckedInAt = Some last; ReportReceivedAt = Some older }
          { linked with LinkedAt = older; CheckedInAt = Some older; ReportReceivedAt = Some last } ] do
        Assert.False(warning boundary contact)
        Assert.True(warning (boundary + 1.0) contact)
        Assert.False(Contact.isQuiet (boundary + 1.0) { contact with RevokedAt = Some boundary })
