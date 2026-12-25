module Dataline.Worker.Core.Tests.SetupPageTests

open System.Net
open System.Text.RegularExpressions
open Xunit
open Dataline.Worker.Core

let private decoded (html: string) =
    WebUtility.HtmlDecode html |> Option.ofObj |> Option.defaultValue ""

let private page (testFlight: string) =
    SetupPage.render
        "n"
        { SharingWith = "Sam"
          Code = "abcdefghijklmnop"
          PageUrl = "https://dataline.example/join/abcdefghijklmnop"
          TestFlight = SetupPage.TestFlightLink.parse testFlight }
    |> decoded

let private links (html: string) =
    [ for found in Regex.Matches(html, "<a [^>]*href=\"([^\"]*)\"") -> found.Groups.[1].Value ]

let private stepTitles (html: string) =
    [ for found in Regex.Matches(html, "<li><span[^>]*>\\d</span><div><h2>([^<]*)</h2>") -> found.Groups.[1].Value ]

let private appStore = "https://apps.apple.com/app/testflight/id899247664?mt=12"
let private connect = "dataline://link?code=abcdefghijklmnop"

[<Fact>]
let ``with a TestFlight link each of the three steps has its button`` () =
    let html = page "https://testflight.apple.com/join/AbC123xy"
    Assert.Equal<string list>([ "Get TestFlight"; "Get dataline"; "Connect it to Sam" ], stepTitles html)
    Assert.Equal<string list>([ appStore; "https://testflight.apple.com/join/AbC123xy"; connect ], links html)

[<Fact>]
let ``without a TestFlight link step 2 says dataline isn't ready and has no button`` () =
    let html = page ""
    Assert.Equal<string list>([ "Get TestFlight"; "Get dataline"; "Connect it to Sam" ], stepTitles html)
    Assert.Equal<string list>([ appStore; connect ], links html)
    Assert.Contains("dataline isn't ready to install yet. Stop here and tell Sam.", html)

let private closedByDefault (html: string) =
    [ for found in Regex.Matches(html, "<h2>([^<]*)</h2><p>[^<]*</p><a [^>]*>.*?</a><details class=\"stuck\"><summary>Stuck on this step\\?</summary>") ->
          found.Groups.[1].Value ]

[<Fact>]
let ``each step shows a title, one line and a button, with the rest folded under it`` () =
    let html = page "https://testflight.apple.com/join/AbC123xy"
    Assert.Equal<string list>([ "Get TestFlight"; "Get dataline"; "Connect it to Sam" ], closedByDefault html)
    Assert.DoesNotContain("<details open", html)

[<Fact>]
let ``a step without a button has nothing folded under it`` () =
    let html = page ""
    Assert.Equal<string list>([ "Get TestFlight"; "Connect it to Sam" ], closedByDefault html)
    Assert.Equal(2, Regex.Matches(html, "<details class=\"stuck\">").Count)

[<Fact>]
let ``the macOS requirement comes before the first step`` () =
    let html = page ""
    let needs = html.IndexOf "Needs macOS 26 or newer: Apple menu, About This Mac. Older? Stop and tell Sam."
    Assert.InRange(needs, 1, html.IndexOf "<h2>Get TestFlight</h2>")

[<Fact>]
let ``only the links that would leave the page open in a new tab`` () =
    let html = page "https://testflight.apple.com/join/AbC123xy"
    Assert.Equal(2, Regex.Matches(html, "target=\"_blank\" rel=\"noopener noreferrer\"").Count)
    Assert.DoesNotContain($"href=\"{connect}\" target", html)

[<Theory>]
[<InlineData("   ")>]
[<InlineData("http://testflight.apple.com/join/AbC123")>]
[<InlineData("javascript:alert(1)//testflight.apple.com/join/AbC123")>]
[<InlineData("//testflight.apple.com/join/AbC123")>]
[<InlineData("testflight.apple.com/join/AbC123")>]
[<InlineData("https://testflight.apple.com.evil.example/join/AbC123")>]
[<InlineData("https://testflight.apple.com@evil.example/join/AbC123")>]
[<InlineData("https://testflight-apple.com/join/AbC123")>]
[<InlineData("https://evil.example/https://testflight.apple.com/join/AbC123")>]
[<InlineData("https://testflight.apple.com:8443/join/AbC123")>]
[<InlineData("https://testflight.apple.com/join/AbC123\"><a href=\"https://evil.example")>]
[<InlineData("https://testflight.apple.com/join/AbC123\nhttps://evil.example")>]
[<InlineData("https://testflight.apple.com/join/../../evil")>]
[<InlineData("https://testflight.apple.com/")>]
let ``a TESTFLIGHT_URL that isn't a testflight.apple.com join link never becomes a link`` (value: string) =
    let html = page value
    Assert.Equal<string list>([ appStore; connect ], links html)
    Assert.Contains("isn't ready to install yet", html)

[<Fact>]
let ``spaces around a pasted TestFlight link don't matter`` () =
    Assert.Contains("https://testflight.apple.com/join/AbC123", links (page " https://testflight.apple.com/join/AbC123\n"))

[<Fact>]
let ``a phone gets the link to send or copy, and no step buttons`` () =
    let html = page "https://testflight.apple.com/join/AbC123"
    let phone = html.Substring(html.IndexOf "<div class=\"on-phone\">")
    Assert.Contains("data-share=\"https://dataline.example/join/abcdefghijklmnop\"", phone)
    Assert.Contains("<p class=\"address\">https://dataline.example/join/abcdefghijklmnop</p>", phone)
    Assert.Empty(links phone)

[<Fact>]
let ``a dead link says who to ask and that a switch in dataline means it's done`` () =
    let html = decoded (SetupPage.closed "n" "Sam")
    Assert.Contains("If dataline on your Mac already shows the switch “Share call reports with Sam”, you're all set.", html)
    Assert.Contains("If not, ask Sam for a new link.", html)
    Assert.DoesNotContain("<script", html)
