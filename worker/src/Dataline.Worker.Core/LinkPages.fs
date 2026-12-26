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
      Contact: Contact.History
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
        match device.Contact.RevokedAt with
        | Some revoked -> $"Sharing ended {ago now revoked}"
        | None -> $"Linked {ago now device.Contact.LinkedAt}"

    let seen =
        match device.Contact.CheckedInAt, device.Contact.ReportReceivedAt with
        | None, None -> ""
        | _ -> $", last contact {ago now (Contact.latest device.Contact)}"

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
          (match device.Contact.RevokedAt with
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

let message (nonce: string) (title: string) (detail: string) =
    page nonce NoNav title [ sheet [ el "h1" [] [ text title ]; el "p" [] [ text detail ] ] ]
