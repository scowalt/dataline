module Dataline.Worker.Core.Layout

open Dataline.Worker.Core.Html
open Dataline.Worker.Core.Meaning
open Dataline.Worker.Core.Wording

type Nav =
    | OwnerNav
    | NoNav

let private nav =
    el "nav" [] [ el "a" [ "href", "/" ] [ text "All calls" ]; el "a" [ "href", "/links" ] [ text "Devices" ] ]

let document (nonce: string) (title: string) (head: Node list) (body: Node list) =
    Html.document (
        el
            "html"
            [ "lang", "en" ]
            [ el
                  "head"
                  []
                  [ yield el "meta" [ "charset", "utf-8" ] []
                    yield el "meta" [ "name", "viewport"; "content", "width=device-width,initial-scale=1" ] []
                    yield el "title" [] [ text title ]
                    yield el "link" [ "rel", "icon"; "href", "data:," ] []
                    yield Stylesheet(nonce, Style.css)
                    yield! head ]
              el "body" [] [ el "main" [] body ] ]
    )

let page (nonce: string) (links: Nav) (title: string) (body: Node list) =
    let chrome =
        match links with
        | OwnerNav -> [ nav ]
        | NoNav -> []

    document nonce title [] (chrome @ body)

let sheet (children: Node list) = el "section" [ cls "sheet" ] children

let tip (label: string) (explanation: string) =
    el "button" [ "type", "button"; cls "tip"; "aria-label", label; "data-t", explanation ] [ text "?" ]

let private iconPaths (part: Part) =
    match part with
    | MacPart -> [ "M5 5h14v10H5zM2 19h20" ]
    | RouterPart -> [ "M4 14h16v5H4zM8 14V6M16 14V6M8 16.5h.01" ]
    | ModemPart -> [ "M7 3h10v18H7zM12 7v.01M12 11v.01M12 15v.01" ]
    | IspPart -> [ "M12 21V10M8 21h8M7.8 13a6 6 0 0 1 0-8M16.2 13a6 6 0 0 0 0-8M12 9.5v-.1" ]
    | InternetPart ->
        [ "M3 12a9 9 0 1 0 18 0a9 9 0 1 0-18 0"
          "M3 12h18M12 3c3 3 3 15 0 18M12 3c-3 3-3 15 0 18" ]

let private conditionClass (condition: Condition) =
    match condition with
    | Fine -> "fine"
    | Broken -> "broken"
    | Unsure -> "unsure"

let private partHelp (part: Part) =
    match part with
    | ModemPart -> Some "The box that connects the home to the internet provider. It may be the same box as the router."
    | IspPart -> Some "The internet provider, the company that sells the home its internet."
    | _ -> None

let chainPicture (chain: Chain) =
    let drawNode (node: ChainNode) (incoming: Condition option) =
        let help =
            partHelp node.Part
            |> Option.map (fun explanation -> tip $"What {node.Name} means" explanation)
            |> Option.toList

        let link =
            incoming
            |> Option.map (fun condition -> $" in-{conditionClass condition}")
            |> Option.defaultValue ""

        el
            "div"
            [ cls $"node {conditionClass node.Condition}{link}" ]
            [ el
                  "div"
                  [ cls "dot" ]
                  [ el
                        "svg"
                        [ cls "ic"; "viewBox", "0 0 24 24"; "aria-hidden", "true" ]
                        [ for d in iconPaths node.Part -> el "path" [ "d", d ] [] ] ]
              el "div" [] (text node.Name :: help)
              el "small" [] [ text node.Status ] ]

    let incoming = None :: (chain.Links |> List.map Some)
    el "div" [ cls "chain" ] (List.map2 drawNode chain.Nodes incoming)

let stepList (steps: Step list) =
    el
        "ol"
        [ cls "steps" ]
        [ for step in steps ->
              el "li" [] [ el "div" [] [ el "b" [] [ text step.Title ]; el "span" [] [ text step.Detail ] ] ] ]
