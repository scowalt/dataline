module Dataline.Worker.Core.Tests.SetupPageTests

open System
open System.Net
open System.Text.RegularExpressions
open Xunit
open Dataline.Worker.Core

let private decoded (html: string) =
    WebUtility.HtmlDecode html |> Option.ofObj |> Option.defaultValue ""

let private installer =
    "https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip"

let private page (configured: string) =
    SetupPage.render
        "n"
        { SharingWith = "Sam"
          Code = "abcdefghijklmnop"
          PageUrl = "https://dataline.example/join/abcdefghijklmnop"
          CanDownload = SetupPage.offersDownload (Some configured) }
    |> decoded

let private links (html: string) =
    [ for found in Regex.Matches(html, "<a [^>]*href=\"([^\"]*)\"") -> found.Groups.[1].Value ]

let private stepTitles (html: string) =
    [ for found in Regex.Matches(html, "<li><span[^>]*>\\d</span><div><h2>([^<]*)</h2>") -> found.Groups.[1].Value ]

let private titles = [ "Download dataline"; "Open Install dataline"; "Connect it to Sam" ]
let private connect = "dataline://link?code=abcdefghijklmnop"

[<Fact>]
let ``with the release address, step 1 downloads in the same tab`` () =
    let html = page installer
    Assert.Equal<string list>(titles, stepTitles html)
    Assert.Equal<string list>([ installer; connect ], links html)
    Assert.DoesNotContain("target=", html)

[<Fact>]
let ``with no address, step 1 says dataline isn't ready and has no button`` () =
    let html = page ""
    Assert.Equal<string list>(titles, stepTitles html)
    Assert.Equal<string list>([ connect ], links html)
    Assert.Contains("dataline isn't ready to install yet. Stop here and tell Sam.", html)

[<Theory>]
[<InlineData("   ")>]
[<InlineData(" https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip")>]
[<InlineData("https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip\n")>]
[<InlineData("https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip?x=1")>]
[<InlineData("http://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip")>]
[<InlineData("https://github.com/scowalt/dataline/releases/download/v1.0.0/Install-dataline.zip")>]
[<InlineData("https://github.com/someone/dataline/releases/latest/download/Install-dataline.zip")>]
[<InlineData("https://github.com.evil.example/scowalt/dataline/releases/latest/download/Install-dataline.zip")>]
[<InlineData("javascript:alert(1)")>]
[<InlineData("\"><a href=\"https://evil.example")>]
let ``any other DOWNLOAD_URL never becomes a link`` (configured: string) =
    let html = page configured
    Assert.Equal<string list>([ connect ], links html)
    Assert.Contains("isn't ready to install yet", html)

let private folded (html: string) =
    [ for found in
          Regex.Matches(
              html,
              "<h2>([^<]*)</h2><p>[^<]*</p>(?:<a [^>]*>[^<]*</a>|<p class=\"file\"><img [^>]*>[^<]*</p>)<details class=\"stuck\"><summary>Stuck on this step\\?</summary>"
          ) -> found.Groups.[1].Value ]

[<Fact>]
let ``each step shows a title and one line, with its help folded`` () =
    let html = page installer
    Assert.Equal<string list>(titles, folded html)
    Assert.DoesNotContain("<details open", html)

[<Fact>]
let ``a step without a button to press has no help folded under it`` () =
    let html = page ""
    Assert.Equal<string list>([ "Open Install dataline"; "Connect it to Sam" ], folded html)
    Assert.Equal(2, Regex.Matches(html, "<details class=\"stuck\">").Count)

[<Fact>]
let ``step 2 pictures the file to open, with an icon that needs no request`` () =
    let found =
        Regex.Match(page installer, "<img src=\"data:image/png;base64,([^\"]+)\" alt=\"\"[^>]*>Install dataline</p>")

    Assert.True found.Success
    let icon = Convert.FromBase64String found.Groups.[1].Value
    Assert.Equal<byte array>([| 137uy; 80uy; 78uy; 71uy |], Array.truncate 4 icon)
    Assert.InRange(icon.Length, 1, 8192)

[<Fact>]
let ``step 3's help starts with clicking Connect again, before reinstalling`` () =
    let html = page installer
    let help = html.Substring(html.IndexOf "<h2>Connect it to Sam</h2>")
    let bullets = [ for found in Regex.Matches(help, "<li>([^<]*)") -> found.Groups.[1].Value ]

    Assert.Equal<string list>(
        [ "Nothing happens? Click Connect again. Still nothing? Do step 2 again."
          "“The address is invalid”? Do step 2 again, then click Connect." ],
        List.truncate 2 bullets
    )

[<Fact>]
let ``what gets shared separates Sam's call reports from PostHog's error reports`` () =
    let details = Regex.Match(page installer, "(?s)What gets shared(.*?)</details>").Groups.[1].Value

    Assert.Contains(
        "If dataline can't read or save a report while sharing is on, PostHog gets the error type, macOS and dataline's build number",
        details
    )

    Assert.Matches("(?s)What Sam gets.*When each Zoom call.*What PostHog gets.*If dataline", details)
    Assert.Contains("only when you click Share to link or relink your Mac", details)

[<Fact>]
let ``nothing sends anyone to TestFlight or the App Store`` () =
    for html in [ page installer; page ""; SetupPage.closed "n" "Sam"; SetupPage.unavailable "n" "Sam" ] do
        let besidesTheWarning = html.Replace("Says it isn't from the App Store?", "")
        Assert.DoesNotMatch("(?i)testflight|app ?store", besidesTheWarning)

[<Fact>]
let ``the installer checks macOS and the page offers help for older Macs`` () =
    for html in [ page installer; page "" ] do
        let notice = html.IndexOf "The installer checks your macOS version for you."
        Assert.InRange(notice, 1, html.IndexOf "<h2>Download dataline</h2>")
        Assert.DoesNotContain("About This Mac", html)
        Assert.DoesNotContain("Needs macOS 26 or newer", html)
        Assert.Matches(@"Says this Mac needs macOS 26\? Stop and tell [^<.]+\.", html)

[<Fact>]
let ``a phone gets the link to send or copy, and no step buttons`` () =
    let html = page installer
    let phone = html.Substring(html.IndexOf "<div class=\"on-phone\">")
    Assert.Contains("data-share=\"https://dataline.example/join/abcdefghijklmnop\"", phone)
    Assert.Contains("<p class=\"address\">https://dataline.example/join/abcdefghijklmnop</p>", phone)
    Assert.Empty(links phone)

[<Fact>]
let ``a closed link explains what to do when sharing is on, paused or not set up`` () =
    let html = decoded (SetupPage.closed "n" "Sam")
    Assert.Contains("Open dataline on your Mac and look for the switch “Share call reports with Sam”.", html)
    Assert.Contains("If it's on, you're all set.", html)
    Assert.Contains("If it's off, sharing is paused. Turn it back on to resume.", html)
    Assert.Contains("If you don't see the switch, ask Sam for a new link.", html)
    Assert.DoesNotContain("<script", html)
