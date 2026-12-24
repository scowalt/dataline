module Dataline.Worker.Core.Tests.PatternTests

open Xunit
open Dataline.Worker.Core
open Dataline.Worker.Core.Meaning
open Dataline.Worker.Core.Report
open Dataline.Worker.Core.Tests.Fixtures

let private drop blame at : Pattern.Drop =
    let culprit =
        match blame with
        | OnModemOrLine -> ModemOrLine None
        | OnWifi -> WifiAtFault
        | OnWifiOrRouter -> WifiOrRouterAtFault
        | OnRouter
        | OnCableOrRouter -> RouterAtFault
        | OnIsp -> IspAtFault
        | Unclear -> Undetermined None

    { At = at
      Meaning = meaningOf Wifi (incident culprit)
      Link = Wifi
      Day = "Dec 18" }

let private drops blames = blames |> List.mapi (fun i blame -> drop blame (float i))

let private titles (found: Step list) = found |> List.map (fun step -> step.Title)

let private suggestsContacting (found: Step list) =
    titles found |> List.exists (fun title -> title.StartsWith "Contact the ISP")

[<Fact>]
let ``contacting the ISP starts at the third drop past the router`` () =
    Assert.False(suggestsContacting (Pattern.steps (drops [ OnModemOrLine; OnIsp ])))
    Assert.True(suggestsContacting (Pattern.steps (drops [ OnModemOrLine; OnIsp; OnModemOrLine ])))
    Assert.False(suggestsContacting (Pattern.steps (drops [ OnWifi; OnRouter; Unclear; OnWifi ])))

[<Fact>]
let ``the contact step shows the counts it rests on`` () =
    let step = (Pattern.steps (drops [ OnModemOrLine; OnModemOrLine; OnIsp; OnWifi ])).Head
    Assert.Contains("3 drops", step.Detail)
    Assert.Contains("2 on the modem or line, 1 in the ISP's network", step.Detail)

[<Fact>]
let ``one drop is not a pattern`` () =
    Assert.Equal<string list>([ "One drop isn't a pattern yet." ], Pattern.summary (drops [ OnModemOrLine ]))
    Assert.False(suggestsContacting (Pattern.steps (drops [ OnModemOrLine ])))

[<Fact>]
let ``the headline counts the drops one culprit explains`` () =
    let five = drops [ OnModemOrLine; OnModemOrLine; OnModemOrLine; OnModemOrLine; OnWifi ]
    Assert.Equal("4 of Sam's 5 drops were the modem or the ISP's line", Pattern.headline "Sam" 6 five)
    Assert.Equal("All 2 of Sam's drops were the Wi‑Fi", Pattern.headline "Sam" 2 (drops [ OnWifi; OnWifi ]))
    Assert.Equal("2 drops for Sam, with no single cause", Pattern.headline "Sam" 2 (drops [ OnWifi; OnRouter ]))
    Assert.Equal("The cause isn't clear for 2 of Sam's 3 drops", Pattern.headline "Sam" 2 (drops [ Unclear; Unclear; OnWifi ]))
    Assert.Equal("No drops in Sam's 1 call", Pattern.headline "Sam" 1 [])
    Assert.Equal("No calls from Sam yet", Pattern.headline "Sam" 0 [])

[<Fact>]
let ``the tally adds up to the drops`` () =
    let five = drops [ OnModemOrLine; OnIsp; Unclear; OnWifi; OnWifi ]
    Assert.Equal(5, Pattern.tally five |> List.sumBy snd)

[<Fact>]
let ``wifiOrRouter has its own row and is split into neither`` () =
    let counts = Pattern.tally (drops [ OnWifiOrRouter; OnWifiOrRouter; OnWifi ])
    Assert.Contains((OnWifiOrRouter, 2), counts)
    Assert.Contains((OnWifi, 1), counts)
    Assert.Contains((OnRouter, 0), counts)
    Assert.False(suggestsContacting (Pattern.steps (drops [ OnWifiOrRouter; OnWifiOrRouter; OnWifiOrRouter ])))
