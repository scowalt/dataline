module Dataline.Worker.Core.Tests.WordingTests

open Xunit
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Meaning
open Dataline.Worker.Core.Wording
open Dataline.Worker.Core.Tests.Fixtures

[<Fact>]
let ``the headline names the culprit and how often`` () =
    let modem = incident (ModemOrLine(Some true))
    Assert.Equal("Sam's modem or the ISP's line cut out twice", headline "Sam" true Wifi [ modem; modem ])
    Assert.Equal("Sam's Wi‑Fi cut out once", headline "Sam" true Wifi [ incident WifiAtFault ])
    Assert.Equal("Sam's router was too slow for video once", headline "Sam" true Wifi [ { incident RouterAtFault with Severity = Degraded } ])
    Assert.Equal("The ISP's network cut out once", headline "Sam" true Wifi [ incident IspAtFault ])
    Assert.Equal("Sam's call cut out once, and the cause isn't clear", headline "Sam" true Wifi [ incident (Undetermined None) ])
    Assert.Equal("No trouble on this call", headline "Sam" true Wifi [])

[<Fact>]
let ``different culprits are called out`` () =
    Assert.Equal("2 drops on this call, with different causes", headline "Sam" true Wifi [ incident WifiAtFault; incident RouterAtFault ])

    Assert.Equal(
        "2 drops on this call, not all with a clear cause",
        headline "Sam" true Wifi [ incident WifiAtFault; incident (Undetermined None) ]
    )

[<Theory>]
[<InlineData("yes", "points to the line more than the modem")>]
[<InlineData("no", "weak evidence")>]
[<InlineData("unknown", "no separate modem to check")>]
let ``modem or line wording follows what the modem did`` (answered: string) (expected: string) =
    let homeBox =
        match answered with
        | "yes" -> Some true
        | "no" -> Some false
        | _ -> None

    let drop = incident (ModemOrLine homeBox)
    Assert.Contains(expected, reason (call [ drop ]) OnModemOrLine [ drop ])

let private stepsFor = steps (fun _ -> "2:14 PM") Wifi

let private boxes = [ "Restart"; "Check the cable"; "router"; "modem"; "Wi‑Fi" ]

[<Theory>]
[<InlineData("vpn")>]
[<InlineData("noHealthyBaseline")>]
[<InlineData("routerNeverAnswered")>]
[<InlineData("ispEdgeUnknown")>]
[<InlineData("notEnoughEvidence")>]
[<InlineData("phoneHotspot")>]
[<InlineData("none")>]
let ``an unclear cause never suggests a box`` (name: string) =
    let why =
        match name with
        | "vpn" -> Some VpnOn
        | "noHealthyBaseline" -> Some NoHealthyBaseline
        | "routerNeverAnswered" -> Some RouterNeverAnswered
        | "ispEdgeUnknown" -> Some IspEdgeUnknown
        | "notEnoughEvidence" -> Some NotEnoughEvidence
        | "phoneHotspot" -> Some PhoneHotspot
        | _ -> None

    let suggested =
        stepsFor [ incident (Undetermined why) ]
        |> List.map (fun step -> step.Title + " " + step.Detail)
        |> String.concat " "

    Assert.NotEmpty suggested

    for box in boxes do
        Assert.DoesNotContain(box, suggested)

[<Fact>]
let ``an unclear cause says which parts answered`` () =
    let drop = incident (Undetermined(Some IspEdgeUnknown))

    Assert.Equal(
        Some "The router and the modem answered, and the ISP's first machine and the internet didn't answer.",
        knownFacts (call [ drop ]) drop
    )

[<Fact>]
let ``a part that never answers is not called silent`` () =
    let drop = incident (Undetermined None)
    let report = { call [ drop ] with Legs = [ setup RouterLeg true; setup IspEdgeLeg false ] }
    Assert.Equal(NotMeasured, answerDuring report drop IspEdgeLeg)

[<Fact>]
let ``steps for two culprits are combined without repeats`` () =
    let found = stepsFor [ incident WifiAtFault; incident WifiAtFault; incident IspAtFault ]
    Assert.Equal(found.Length, (List.distinct found).Length)
    Assert.Equal(5, found.Length)

[<Fact>]
let ``only the broken part of the chain is marked`` () =
    for culprit in [ WifiAtFault; WifiOrRouterAtFault; RouterAtFault; ModemOrLine None; IspAtFault ] do
        let drop = incident culprit
        let picture = chain (call [ drop ]) (meaningOf Wifi drop).Blame [ drop ]
        let broken = (picture.Links |> List.filter ((=) Broken)).Length + (picture.Nodes |> List.filter (fun n -> n.Condition = Broken)).Length
        Assert.InRange(broken, 1, 2)

    let unclear = incident (Undetermined None)
    let picture = chain (call [ unclear ]) Unclear [ unclear ]
    Assert.DoesNotContain(Broken, picture.Links)
    let marked = picture.Nodes |> List.filter (fun node -> node.Condition = Broken)
    Assert.Equal<Part list>([ InternetPart ], marked |> List.map (fun node -> node.Part))

[<Fact>]
let ``wifiOrRouter names both, then restarts, moves closer and only then tries a cable`` () =
    let drop = incident WifiOrRouterAtFault
    Assert.Equal("Sam's Wi‑Fi or router cut out once", headline "Sam" true Wifi [ drop ])
    let why = reason (call [ drop ]) OnWifiOrRouter [ drop ]
    Assert.Contains("The Wi‑Fi or the router failed", why)
    Assert.DoesNotContain("restart", why)

    Assert.Equal<string list>(
        [ "Restart the router once"
          "Move closer to the router for calls"
          "If it keeps happening, try a call with a cable to the router" ],
        stepsFor [ drop ] |> List.map (fun step -> step.Title)
    )

    Assert.Contains("Many MacBooks need an adapter", (List.last (stepsFor [ drop ])).Detail)

[<Theory>]
[<InlineData("noHealthyBaseline", "already down")>]
[<InlineData("routerNeverAnswered", "ignores dataline's checks even when all is well")>]
[<InlineData("ispEdgeUnknown", "doesn't answer reliably enough to judge")>]
[<InlineData("phoneHotspot", "says nothing about the home's internet")>]
[<InlineData("vpn", "A VPN hid the path")>]
[<InlineData("notEnoughEvidence", "worked earlier in the call")>]
let ``each undetermined reason says what it means`` (name: string) (expected: string) =
    let why =
        match name with
        | "noHealthyBaseline" -> NoHealthyBaseline
        | "routerNeverAnswered" -> RouterNeverAnswered
        | "ispEdgeUnknown" -> IspEdgeUnknown
        | "vpn" -> VpnOn
        | "phoneHotspot" -> PhoneHotspot
        | _ -> NotEnoughEvidence

    let drop = incident (Undetermined(Some why))
    Assert.Contains(expected, reason (call [ drop ]) Unclear [ drop ])

[<Fact>]
let ``with no healthy baseline, silence is still reported`` () =
    let drop = incident (Undetermined(Some NoHealthyBaseline))
    let never = [ for leg in [ RouterLeg; HomeBoxLeg; IspEdgeLeg; InternetLeg ] -> setup leg false ]
    let report = { call [ drop ] with Legs = never }
    Assert.Equal(Silent, answerDuring report drop IspEdgeLeg)
    Assert.Equal(Silent, answerDuring report drop InternetLeg)
