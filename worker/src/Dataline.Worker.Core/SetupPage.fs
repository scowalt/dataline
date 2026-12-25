module Dataline.Worker.Core.SetupPage

open System.Text.RegularExpressions
open Dataline.Worker.Core.Html

let private testFlightInMacAppStore = "https://apps.apple.com/app/testflight/id899247664?mt=12"

type TestFlightLink =
    private
    | TestFlightLink of string

    member this.Url =
        let (TestFlightLink url) = this
        url

module TestFlightLink =
    let parse (value: string) =
        let url = value.Trim()

        if Regex.IsMatch(url, @"^https://testflight\.apple\.com/join/[A-Za-z0-9]+$") then
            Some(TestFlightLink url)
        else
            None

type Invitation =
    { SharingWith: string
      Code: string
      PageUrl: string
      TestFlight: TestFlightLink option }

let private script =
    """(()=>{
const root=document.documentElement,agent=navigator.userAgent;
root.classList.add("js");
const tablet=/Macintosh/.test(agent)&&!/Chrome\/|Firefox\//.test(agent)&&navigator.maxTouchPoints>1;
if(!/iPhone|iPad|iPod|Android/.test(agent)&&!tablet)return;
root.classList.add("phone");
if(navigator.share)root.classList.add("can-share");
document.addEventListener("click",event=>{
const share=event.target.closest("[data-share]");
if(share)navigator.share({url:share.dataset.share}).catch(failure=>{if(failure.name!=="AbortError")root.classList.remove("can-share")});
if(event.target.closest("[data-steps]")){root.classList.remove("phone");document.querySelector(".on-mac h1").focus()}
});
})()"""

let private paragraph (value: string) = el "p" [] [ text value ]

let private hint (value: string) = el "p" [ cls "hint" ] [ text value ]

let private pageLink (url: string) = el "p" [ cls "address" ] [ text url ]

let private newTab (style: string) (url: string) (label: string) =
    el
        "a"
        [ cls style; "href", url; "target", "_blank"; "rel", "noopener noreferrer" ]
        [ text label
          el "span" [ cls "unseen" ] [ text " (opens in a new tab)" ] ]

let private step (number: int) (title: string) (content: Node list) =
    el
        "li"
        []
        [ el "span" [ cls "n"; "aria-hidden", "true" ] [ text (string number) ]
          el "div" [] (el "h2" [] [ text title ] :: content) ]

let private stuck (bullets: Node list list) =
    el
        "details"
        [ cls "stuck" ]
        [ el "summary" [] [ text "Stuck on this step?" ]
          el "ul" [] [ for bullet in bullets -> el "li" [] bullet ] ]

let private getTestFlight =
    step
        1
        "Get TestFlight"
        [ paragraph "Apple's free app for installing dataline. Install it, then come back here."
          newTab "go first" testFlightInMacAppStore "Get TestFlight"
          stuck
              [ [ text "Browser asks to open the App Store? Say yes." ]
                [ text "On a web page? Click View in Mac App Store." ]
                [ text "Click Get (or a cloud with an arrow), then Install. It may ask for your Apple password." ]
                [ text "Button says Open? You already have it." ] ] ]

let private getDataline (who: string) (testFlight: TestFlightLink option) =
    let content =
        match testFlight with
        | Some link ->
            [ paragraph "Click Get dataline. In TestFlight, click Accept if you see it, then Install. Then come back here."
              newTab "go" link.Url "Get dataline"
              stuck
                  [ [ text "On a web page? Click View in TestFlight." ]
                    [ text "Say yes to TestFlight's terms and automatic updates." ]
                    [ text "No dataline in TestFlight? Click Get dataline again." ]
                    [ text $"No Install button? Your Mac may be older than macOS 26. Tell {who}." ] ] ]
        | None -> [ paragraph $"dataline isn't ready to install yet. Stop here and tell {who}." ]

    step 2 "Get dataline" content

let private connect (invitation: Invitation) =
    let who = invitation.SharingWith

    step
        3
        $"Connect it to {who}"
        [ paragraph $"Click Connect, then Share. You're done when “Share call reports with {who}” is on."
          el "a" [ cls "go"; "href", $"dataline://link?code={invitation.Code}" ] [ text "Connect" ]
          stuck
              [ [ text "Browser asks to open dataline? Say yes." ]
                [ text
                      "“The address is invalid”, or nothing happens? Do step 2 again, click Update if you see it, then Open. Then click Connect." ]
                [ text
                      "Still nothing? Open this page in Safari. Some apps' own browsers block the button. To copy the link, click it, then press Command and C."
                  pageLink invitation.PageUrl ]
                [ text $"After that, tell {who} what you see." ] ] ]

let private shared (who: string) =
    let items (values: string list) =
        el "ul" [] [ for value in values -> el "li" [] [ text value ] ]

    el
        "details"
        []
        [ el "summary" [] [ text "What gets shared" ]
          el "h2" [] [ text "What is shared" ]
          items
              [ "When each Zoom call started and ended, and when the internet dropped or slowed"
                "Whether your Wi‑Fi, router, modem and internet provider answered, how fast, and the addresses of those boxes and of the route past them"
                "Your internet provider's name, your time zone, whether you used Wi‑Fi, a cable or a phone's hotspot, how strong the Wi‑Fi signal was, whether a VPN was on, and dataline's version"
                "Once a day, that dataline is running" ]
          el "h2" [] [ text "What is never shared" ]
          items
              [ "Your Wi‑Fi network's name, your public IP address or your location"
                "The meeting, who was in it, or anything said or shown" ]
          el
              "p"
              [ cls "note" ]
              [ text
                    $"Reports are deleted after 180 days, and you can stop sharing at any time. Cloudflare's recovery copy can keep a deleted report for up to 30 more days, which only {who} can restore." ] ]

let private onMac (invitation: Invitation) =
    let who = invitation.SharingWith

    el
        "div"
        [ cls "on-mac" ]
        [ el "h1" [ "tabindex", "-1" ] [ text $"Let {who} help with your internet" ]
          el
              "p"
              [ cls "lede" ]
              [ text $"dataline is a small app that tells {who} why your Zoom calls cut out." ]
          el "p" [ cls "unscripted" ] [ text "On a phone or tablet? Open this page on your Mac instead." ]
          el "p" [ cls "needs" ] [ text $"Needs macOS 26 or newer: Apple menu, About This Mac. Older? Stop and tell {who}." ]
          el
              "ol"
              [ cls "setup-steps"; "role", "list" ]
              [ getTestFlight; getDataline who invitation.TestFlight; connect invitation ]
          hint "dataline never sees your calls, who is on them, or anything said."
          shared who ]

let private onPhone (invitation: Invitation) =
    el
        "div"
        [ cls "on-phone" ]
        [ el "h1" [] [ text "Open this on your Mac" ]
          paragraph $"{invitation.SharingWith} wants to help with your internet, and that part happens on your Mac."
          el
              "div"
              [ cls "with-share" ]
              [ el "button" [ cls "go first"; "type", "button"; "data-share", invitation.PageUrl ] [ text "Send this link to my Mac" ]
                hint "Pick AirDrop and then your Mac, or email it to yourself and open the email on your Mac." ]
          el
              "div"
              [ cls "without-share" ]
              [ hint "Press and hold this link to copy it. Email it to yourself, then open the email on your Mac."
                pageLink invitation.PageUrl ]
          el "button" [ cls "quiet"; "type", "button"; "data-steps", "" ] [ text "Already on your Mac? Show the steps" ] ]

let private sheet (children: Node list) =
    el "section" [ cls "sheet setup" ] children

let render (nonce: string) (invitation: Invitation) =
    Layout.document
        nonce
        $"Let {invitation.SharingWith} help with your internet"
        [ Stylesheet(nonce, Style.setup); Script(nonce, script) ]
        [ sheet [ onMac invitation; onPhone invitation ] ]

let private notice (nonce: string) (title: string) (details: string list) =
    Layout.document
        nonce
        title
        [ Stylesheet(nonce, Style.setup) ]
        [ sheet (el "h1" [] [ text title ] :: List.map paragraph details) ]

let closed (nonce: string) (who: string) =
    notice
        nonce
        "This link doesn't work"
        [ "It was already used or has expired."
          $"If dataline on your Mac already shows the switch “Share call reports with {who}”, you're all set."
          $"If not, ask {who} for a new link." ]

let unavailable (nonce: string) (who: string) =
    notice
        nonce
        "Something went wrong"
        [ $"Open this link again in a few minutes. If it keeps happening, tell {who}." ]
