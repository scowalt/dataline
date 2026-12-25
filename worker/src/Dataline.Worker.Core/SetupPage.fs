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
if(!/iPhone|iPad|iPod|Android/.test(agent)&&!(/Macintosh/.test(agent)&&navigator.maxTouchPoints>1))return;
root.classList.add("phone");
if(navigator.share)root.classList.add("can-share");
document.addEventListener("click",event=>{
const button=event.target.closest("[data-share]");
if(button)navigator.share({url:button.dataset.share}).catch(failure=>{if(failure.name!=="AbortError")root.classList.remove("can-share")});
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

let private getTestFlight =
    step
        1
        "Get TestFlight"
        [ paragraph "Apple's free app for trying new apps. Come back to this page when it's installed."
          hint
              "If your browser asks to open the App Store, say yes. If you see a web page, click View in Mac App Store. Then click Get and Install, and enter your Apple password if asked. It's installed when the button says Open."
          newTab "go first" testFlightInMacAppStore "Get TestFlight" ]

let private getDataline (who: string) (testFlight: TestFlightLink option) =
    let content =
        match testFlight with
        | Some link ->
            [ paragraph "In TestFlight, click Accept, then Install. Come back to this page when it's done."
              hint
                  "If you see a web page first, click View in TestFlight. If TestFlight asks you to agree to its terms or to turn on automatic updates, say yes. If you don't see dataline after that, click the button below again."
              hint
                  $"Your Mac needs macOS 26 or newer. To check, open the Apple menu at the top left of your screen and choose About This Mac. If the number after macOS is lower than 26, stop here and tell {who}."
              newTab "go" link.Url "Get dataline" ]
        | None -> [ paragraph $"dataline isn't ready to install yet. Stop here and tell {who}." ]

    step 2 "Get dataline" content

let private connect (invitation: Invitation) =
    let who = invitation.SharingWith

    step
        3
        $"Connect it to {who}"
        [ paragraph "Click Share when dataline asks."
          hint
              $"If your browser asks whether to open dataline, say yes. You're done when dataline shows “Share call reports with {who}” switched on. Then close this page."
          el "a" [ cls "go"; "href", $"dataline://link?code={invitation.Code}" ] [ text "Connect" ]
          el
              "div"
              [ cls "stuck" ]
              [ el "h3" [] [ text "Nothing happened?" ]
                el
                    "ul"
                    []
                    [ el
                          "li"
                          []
                          [ text
                                "“The address is invalid”, or nothing at all: dataline isn't installed or is an old version. Do step 2 again (click Update if TestFlight shows it), click Open once, then click Connect here." ]
                      el
                          "li"
                          []
                          [ text
                                "Still stuck: copy this page's link (click it, then press Command and C) and open it in Safari. Some apps' built-in browsers block the button."
                            pageLink invitation.PageUrl ]
                      el "li" [] [ text $"After that, tell {who} what you see." ] ] ] ]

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
        [ el "h1" [] [ text $"Let {who} help with your internet" ]
          el
              "p"
              [ cls "lede" ]
              [ text $"A small app on your Mac watches your internet during Zoom calls and tells {who} what went wrong." ]
          el "p" [ cls "unscripted" ] [ text "On a phone or tablet? Open this page on your Mac instead." ]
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
                pageLink invitation.PageUrl ] ]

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
