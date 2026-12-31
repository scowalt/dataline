module Dataline.Worker.Core.SetupPage

open Dataline.Worker.Core.Html

let downloadUrl =
    "https://github.com/scowalt/dataline/releases/latest/download/Install-dataline.zip"

let offersDownload (configured: string option) = configured = Some downloadUrl

type Invitation =
    { SharingWith: string
      Code: string
      PageUrl: string
      CanDownload: bool }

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

let private download (who: string) (canDownload: bool) =
    let content =
        if canDownload then
            [ paragraph "It goes to your Downloads folder. If your browser asks, click Allow."
              el "a" [ cls "go first"; "href", downloadUrl ] [ text "Download" ]
              stuck
                  [ [ text "Browser calls the file suspicious or uncommon? It's just new. Click Keep or Download suspicious file." ]
                    [ text "Nothing seems to happen? Look in Downloads. It may already be there." ] ] ]
        else
            [ paragraph $"dataline isn't ready to install yet. Stop here and tell {who}." ]

    step 1 "Download dataline" content

let private installer (who: string) =
    step
        2
        "Open Install dataline"
        [ paragraph "In Downloads, double-click the zip if you see one, then Install dataline. Click Open. When dataline opens, come back here."
          el
              "p"
              [ cls "file" ]
              [ el "img" [ "src", InstallerIcon.dataUrl; "alt", ""; "width", "32"; "height", "32" ] []
                text "Install dataline" ]
          stuck
              [ [ text "Where is Downloads? In the Dock, near the Trash, or in the side list of any Finder window." ]
                [ text $"Says this Mac needs macOS 26? Stop and tell {who}." ]
                [ text
                      "Says it isn't from the App Store? In the Apple menu, open System Settings, then Privacy & Security. Scroll down and click Open Anyway, then Open." ]
                [ text $"Anything else? Tell {who} what you see." ] ] ]

let private connect (invitation: Invitation) =
    let who = invitation.SharingWith

    step
        3
        $"Connect it to {who}"
        [ paragraph
              $"Click Connect until your browser asks. Click Allow or Open dataline, then Share. You're done when “Share call reports with {who}” is on."
          el "a" [ cls "go"; "href", $"dataline://link?code={invitation.Code}" ] [ text "Connect" ]
          stuck
              [ [ text "Nothing happens? Click Connect again. Still nothing? Do step 2 again." ]
                [ text "“The address is invalid”? Do step 2 again, then click Connect." ]
                [ text
                      "Still stuck? Open this page in Safari. Some apps' own browsers block the button. To copy the link, click it, then press Command and C."
                  pageLink invitation.PageUrl ]
                [ text $"After that, tell {who} what you see." ] ] ]

let private shared (who: string) =
    let items (values: string list) =
        el "ul" [] [ for value in values -> el "li" [] [ text value ] ]

    el
        "details"
        []
        [ el "summary" [] [ text "What gets shared" ]
          el "h2" [] [ text $"What {who} gets" ]
          items
              [ "When each Zoom call started and ended, and when the internet dropped or slowed"
                "Whether your Wi‑Fi, router, modem and internet provider answered, how fast, and the addresses of those boxes and of the route past them"
                "Your internet provider's name, your time zone, whether you used Wi‑Fi, a cable or a phone's hotspot, how strong the Wi‑Fi signal was, whether a VPN was on, and dataline's version"
                "Once a day, that dataline is running" ]
          el "h2" [] [ text "What PostHog gets" ]
          items
              [ "If dataline can't read or save a report while sharing is on, PostHog gets the error type, macOS and dataline's build number" ]
          paragraph
              "Error reporting starts only when you click Share to link or relink your Mac. Viewing this page, updating dataline or resuming an older link won't turn it on."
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
          el "p" [ cls "needs" ] [ text "The installer checks your macOS version for you." ]
          el
              "ol"
              [ cls "setup-steps"; "role", "list" ]
              [ download who invitation.CanDownload; installer who; connect invitation ]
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
        [ "It may have expired or already been used."
          $"Open dataline on your Mac and look for the switch “Share call reports with {who}”."
          "If it's on, you're all set."
          "If it's off, sharing is paused. Turn it back on to resume."
          $"If you don't see the switch, ask {who} for a new link." ]

let unavailable (nonce: string) (who: string) =
    notice
        nonce
        "Something went wrong"
        [ $"Open this link again in a few minutes. If it keeps happening, tell {who}." ]
