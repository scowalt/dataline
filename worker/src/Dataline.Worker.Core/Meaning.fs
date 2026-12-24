module Dataline.Worker.Core.Meaning

open Dataline.Worker.Core.Report

type Blame =
    | OnModemOrLine
    | OnWifi
    | OnWifiOrRouter
    | OnRouter
    | OnCableOrRouter
    | OnIsp
    | Unclear

type Side =
    | AtHome
    | PastRouter
    | Untold

type Fix =
    | MoveCloser
    | TellApart
    | CheckCable
    | RestartRouter
    | CheckRouterPower
    | CheckModemCable
    | CheckOutages
    | AskIsp
    | TurnVpnOff
    | NoteBeforeCall
    | KeepTimes
    | KeepPhoneInSignal

type Meaning =
    { Blame: Blame
      Side: Side
      Fix: Fix
      WhyUnclear: string option }

let private known blame side fix =
    { Blame = blame
      Side = side
      Fix = fix
      WhyUnclear = None }

let private unclear side fix why =
    { Blame = Unclear
      Side = side
      Fix = fix
      WhyUnclear = Some why }

let hotspotWhy (drops: int) =
    let says = if drops = 1 then "this drop says" else "these drops say"
    $"The Mac was on a phone's hotspot, so {says} nothing about the home's internet."

let linkOf (callLink: Connection) (incident: Incident) = defaultArg incident.Link callLink

let meaningOf (callLink: Connection) (incident: Incident) : Meaning =
    match incident.Culprit with
    | WifiAtFault -> known OnWifi AtHome MoveCloser
    | WifiOrRouterAtFault -> known OnWifiOrRouter AtHome TellApart
    | RouterAtFault ->
        match linkOf callLink incident with
        | Wired when incident.LinkLost <> Some false -> known OnCableOrRouter AtHome CheckCable
        | Wifi -> known OnRouter AtHome CheckRouterPower
        | Wired
        | OtherConnection -> known OnRouter AtHome RestartRouter
    | ModemOrLine _ -> known OnModemOrLine PastRouter CheckModemCable
    | IspAtFault -> known OnIsp PastRouter CheckOutages
    | Undetermined(Some IspEdgeUnknown) ->
        unclear
            PastRouter
            AskIsp
            "The ISP's first machine doesn't answer reliably enough to judge, so the modem, the line and the ISP can't be told apart."
    | Undetermined(Some VpnOn) ->
        unclear Untold TurnVpnOff "A VPN hid the path, so dataline couldn't see which part failed."
    | Undetermined(Some NoHealthyBaseline) ->
        unclear
            Untold
            NoteBeforeCall
            "The call started with the connection already down, so dataline had nothing working to compare with."
    | Undetermined(Some RouterNeverAnswered) ->
        unclear Untold KeepTimes "The router ignores dataline's checks even when all is well, so its silence says nothing."
    | Undetermined(Some NotEnoughEvidence) ->
        unclear
            Untold
            KeepTimes
            "The connection worked earlier in the call, but the drop was too short or the signs too mixed to name a part."
    | Undetermined(Some PhoneHotspot) -> unclear Untold KeepPhoneInSignal (hotspotWhy 1)
    | Undetermined None -> unclear Untold KeepTimes "dataline couldn't tell which part failed."

let label (blame: Blame) =
    match blame with
    | OnModemOrLine -> "Modem or ISP line"
    | OnWifi -> "Wi‑Fi"
    | OnWifiOrRouter -> "Wi‑Fi or router"
    | OnRouter -> "Router"
    | OnCableOrRouter -> "Cable or router"
    | OnIsp -> "ISP's network"
    | Unclear -> "Cause not clear"

let phrase (blame: Blame) =
    match blame with
    | OnModemOrLine -> "the modem or the ISP's line"
    | OnWifi -> "the Wi‑Fi"
    | OnWifiOrRouter -> "the Wi‑Fi or the router"
    | OnRouter -> "the router"
    | OnCableOrRouter -> "the cable or the router"
    | OnIsp -> "the ISP's network"
    | Unclear -> "unclear"

type Step = { Title: string; Detail: string }

let private step title detail = { Title = title; Detail = detail }

let askIspTitle = "If it keeps dropping, contact the ISP"

let private askIsp = step askIspTitle "Give them the times below and ask them to check the line."

let restartRouter =
    step "Restart the router once" "Unplug it for 30 seconds, then give it a few minutes."

let restartIfStillDropping =
    step "If it still drops, restart the router" restartRouter.Detail

let private moveCloser = step "Move closer to the router for calls" "Fewer walls in between helps too."

let hotspotStep (drops: int) =
    let which = if drops = 1 then "this drop" else "these drops"
    step $"Nothing to fix at home for {which}" "Keep the phone where its signal is good."

let stepsFor (at: string option) (fix: Fix) : Step list =
    match fix with
    | MoveCloser ->
        [ moveCloser
          step "Use the 5 GHz network if the router has one" "Fewer neighbors' networks get in its way."
          step "If it keeps happening, use a cable for calls" "A cable to the router takes Wi‑Fi out of the picture." ]
    | TellApart ->
        [ restartRouter
          moveCloser
          step
              "If it keeps happening, try a call with a cable to the router"
              "If that call is fine, it was the Wi‑Fi. If not, it's the router. Many MacBooks need an adapter for a cable." ]
    | CheckCable ->
        [ step
              "Check the cable between the Mac and the router"
              "Push it in until it clicks at both ends, and see that the router has power."
          step "Try another cable" "Or another port on the router."
          restartIfStillDropping ]
    | RestartRouter ->
        [ restartRouter
          step "Give the router some air" "Nothing stacked on it. A hot router can stop answering."
          step "If it stops answering again, replace it" "If the ISP supplied it, ask them for a new one." ]
    | CheckRouterPower ->
        let title = "Check the router's power and whether it restarted"

        [ step
              (at |> Option.map (fun times -> $"{title} at {times}") |> Option.defaultValue title)
              "Make sure its plug is snug at both ends. Its lights would have gone off or started blinking again."
          step "If it keeps restarting, replace it" "If the ISP supplied it, ask them for a new one." ]
    | CheckModemCable ->
        [ step "Check the cable into the modem" "It should be finger‑tight at the modem and at the wall."
          step "Restart the modem once" "Unplug it for 30 seconds. Wait until its Online light is steady."
          askIsp ]
    | CheckOutages -> [ step "Check the ISP's outage page" "This trouble was outside the home."; askIsp ]
    | AskIsp -> [ askIsp ]
    | TurnVpnOff -> [ step "Turn the VPN off for the next call" "With it off, dataline can see each part of the path." ]
    | NoteBeforeCall ->
        [ step
              "Note whether the internet worked before the next call"
              "dataline needs to see it working to tell what stopped." ]
    | KeepTimes -> [ step "Nothing to change yet" "Keep the times below in case it keeps happening." ]
    | KeepPhoneInSignal -> [ hotspotStep 1 ]
