module Dataline.Worker.Core.LinkPages

open Dataline.Worker.Core.Html
open Dataline.Worker.Core.Layout
open Dataline.Worker.Core.Time
open Dataline.Worker.Core.Wording

let linkLifetime = 14.0 * 86400.0
let maxNameLength = 40

type DeviceRow =
    { Id: string
      Name: string
      LinkedAt: Instant
      RevokedAt: Instant option
      CheckedInAt: Instant option
      AppVersion: string option
      Calls: int }

type NewLink =
    { Name: string
      Url: string
      ExpiresAt: Instant }

let private deviceForm (action: string) (id: string) (button: string) =
    el
        "form"
        [ "method", "post"; "action", action ]
        [ el "input" [ "type", "hidden"; "name", "device"; "value", id ] []
          el "button" [ cls "act"; "type", "submit" ] [ text button ] ]

let private deviceRow (now: Instant) (device: DeviceRow) =
    let status =
        match device.RevokedAt with
        | Some revoked -> $"Sharing ended {ago now revoked}"
        | None -> $"Linked {ago now device.LinkedAt}"

    let seen =
        match device.CheckedInAt with
        | Some at -> $", checked in {ago now at}"
        | None -> ""

    let version =
        device.AppVersion
        |> Option.map (fun version -> $", dataline {version}")
        |> Option.defaultValue ""

    el
        "div"
        [ cls "row device" ]
        [ el
              "div"
              []
              [ el "b" [] [ text device.Name ]
                el "div" [ cls "meta" ] [ text $"""{status}{seen}{version}, {count device.Calls "report"}""" ] ]
          (match device.RevokedAt with
           | None -> deviceForm "/links/revoke" device.Id "Stop sharing"
           | Some _ -> el "span" [] [])
          el
              "details"
              []
              [ el "summary" [] [ text "Delete" ]
                deviceForm "/links/delete" device.Id $"""Delete {device.Name} and {count device.Calls "report"}""" ] ]

let manage (nonce: string) (now: Instant) (created: NewLink option) (problem: string option) (devices: DeviceRow list) =
    let fresh =
        match created with
        | Some link ->
            [ sheet
                  [ el "h2" [] [ text $"Send this link to {link.Name}" ]
                    el "input" [ cls "join"; "readonly", "readonly"; "aria-label", "Join link"; "value", link.Url ] []
                    el
                        "p"
                        [ cls "meta" ]
                        [ text $"It works once and expires {until now link.ExpiresAt}. It isn't shown again." ] ] ]
        | None -> []

    let form =
        sheet
            [ yield el "h1" [] [ text "Devices" ]
              match problem with
              | Some message -> yield el "p" [ cls "note" ] [ text message ]
              | None -> ()
              yield
                  el
                      "form"
                      [ "method", "post"; "action", "/links"; cls "inline" ]
                      [ el
                            "input"
                            [ "name", "name"
                              "required", "required"
                              "maxlength", string maxNameLength
                              "placeholder", "Their name"
                              "aria-label", "Name"
                              "autocomplete", "off" ]
                            []
                        el "button" [ cls "act main"; "type", "submit" ] [ text "Make a join link" ] ] ]

    let list =
        if devices.IsEmpty then
            []
        else
            [ sheet [ el "div" [] (devices |> List.map (deviceRow now)) ] ]

    page nonce OwnerNav "Devices" (form :: fresh @ list)

let join (nonce: string) (sharingWith: string) (code: string) =
    let items (values: string list) =
        el "ul" [] [ for value in values -> el "li" [] [ text value ] ]

    page
        nonce
        NoNav
        "Share call trouble"
        [ sheet
              [ el "h1" [] [ text $"Share call trouble with {sharingWith}" ]
                el
                    "p"
                    []
                    [ text
                          $"When your internet cuts out or slows on a Zoom call, dataline sends {sharingWith} a report, so they can tell you what to fix. You don't have to send anything." ]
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
                          $"Reports are deleted after 180 days, and you can stop sharing at any time. Cloudflare's recovery copy can keep a deleted report for up to 30 more days, which only {sharingWith} can restore." ]
                el "h2" [] [ text "Start" ]
                el "p" [ cls "meta" ] [ text "Install dataline first, then open it from here. It asks you again before sharing." ]
                el "a" [ cls "act main"; "href", $"dataline://link?code={code}" ] [ text "Open dataline" ] ] ]

let message (nonce: string) (title: string) (detail: string) =
    page nonce NoNav title [ sheet [ el "h1" [] [ text title ]; el "p" [] [ text detail ] ] ]
