module Dataline.Worker.Core.Report

open System
open Dataline.Worker.Core.Json
open Dataline.Worker.Core.Time

type Connection =
    | Wifi
    | Wired
    | OtherConnection

type Severity =
    | Outage
    | Degraded

type Leg =
    | RouterLeg
    | HomeBoxLeg
    | IspEdgeLeg
    | InternetLeg

type UnclearReason =
    | NoHealthyBaseline
    | RouterNeverAnswered
    | IspEdgeUnknown
    | VpnOn
    | NotEnoughEvidence
    | PhoneHotspot

type Culprit =
    | WifiAtFault
    | WifiOrRouterAtFault
    | RouterAtFault
    | ModemOrLine of homeBoxAnswered: bool option
    | IspAtFault
    | Undetermined of UnclearReason option

type Provider = { Name: string option; Asn: float option }

type LegSetup =
    { Leg: Leg
      Address: string option
      AnsweredWhenHealthy: bool }

type LegStat =
    { Leg: Leg
      MedianMs: float option
      LossPercent: float option }

type Measure =
    { WifiSignalDBm: float option
      Legs: LegStat list }

type Sample =
    { Offset: float
      SignalDBm: float option
      RouterMs: float option
      HomeBoxMs: float option
      IspEdgeMs: float option
      InternetMs: float option }

type Hop =
    { Ttl: float
      Address: string option
      Ms: float option }

type Trace = { At: Instant; Hops: Hop list }

type Incident =
    { StartedAt: Instant
      EndedAt: Instant option
      Severity: Severity
      Culprit: Culprit
      Link: Connection option
      LinkLost: bool option
      During: Measure option
      After: Measure option
      Series: Sample list
      Traces: Trace list }

type CallReport =
    { App: string
      AppVersion: string
      StartedAt: Instant
      EndedAt: Instant option
      TimeZone: string
      Connection: Connection
      Vpn: bool
      Provider: Provider option
      Legs: LegSetup list
      Incidents: Incident list }

let schemaVersion = 1.0
let maxSamples = 180
let maxBytes = 262144

exception private Invalid of path: string

let private connections = [ "wifi", Wifi; "wired", Wired; "other", OtherConnection ]
let private severities = [ "outage", Outage; "degraded", Degraded ]

let private legs =
    [ "router", RouterLeg; "homeBox", HomeBoxLeg; "ispEdge", IspEdgeLeg; "internet", InternetLeg ]

let private unclearReasons =
    [ "noHealthyBaseline", NoHealthyBaseline
      "routerNeverAnswered", RouterNeverAnswered
      "ispEdgeUnknown", IspEdgeUnknown
      "vpn", VpnOn
      "notEnoughEvidence", NotEnoughEvidence
      "phoneHotspot", PhoneHotspot ]

let private nameIn (table: (string * 'a) list) (value: 'a) =
    table |> List.find (fun (_, known) -> known = value) |> fst

let private required (path: string) (read: string -> Json -> 'a) (name: string) (json: Json) =
    let at = if path = "" then name else $"{path}.{name}"

    match field name json with
    | JNull -> raise (Invalid at)
    | value -> read at value

let private nullable (path: string) (read: string -> Json -> 'a) (name: string) (json: Json) =
    let at = if path = "" then name else $"{path}.{name}"

    match field name json with
    | JNull -> None
    | value -> Some(read at value)

let private string_ (path: string) (json: Json) =
    match json with
    | JString value -> value
    | _ -> raise (Invalid path)

let private number (path: string) (json: Json) =
    match json with
    | JNumber value when not (Double.IsNaN value || Double.IsInfinity value) -> value
    | _ -> raise (Invalid path)

let private bool_ (path: string) (json: Json) =
    match json with
    | JBool value -> value
    | _ -> raise (Invalid path)

let private object_ (path: string) (json: Json) =
    match json with
    | JObject _ -> json
    | _ -> raise (Invalid path)

let private list (read: string -> Json -> 'a) (path: string) (json: Json) : 'a list =
    match json with
    | JArray values -> values |> List.mapi (fun i value -> read $"{path}[{i}]" value)
    | _ -> raise (Invalid path)

let private listOrEmpty (path: string) (read: string -> Json -> 'a) (name: string) (json: Json) =
    nullable path (list read) name json |> Option.defaultValue []

let private oneOf (table: (string * 'a) list) (path: string) (json: Json) =
    let value = string_ path json

    match table |> List.tryFind (fun (name, _) -> name = value) with
    | Some(_, known) -> known
    | None -> raise (Invalid path)

let private instant (path: string) (json: Json) =
    match Time.parse (string_ path json) with
    | Some value -> value
    | None -> raise (Invalid path)

let private timeZone (path: string) (json: Json) =
    let value = string_ path json

    let allowed c =
        Char.IsLetterOrDigit c || c = '_' || c = '+' || c = '-' || c = '/'

    if value.Length < 1 || value.Length > 64 || not (Seq.forall allowed value) then
        raise (Invalid path)

    value

let private culprit (path: string) (json: Json) =
    let json = object_ path json

    let kind =
        oneOf
            [ "wifi", "wifi"
              "wifiOrRouter", "wifiOrRouter"
              "router", "router"
              "modemOrLine", "modemOrLine"
              "isp", "isp"
              "undetermined", "undetermined" ]
            $"{path}.kind"
            (field "kind" json)

    match kind with
    | "wifi" -> WifiAtFault
    | "wifiOrRouter" -> WifiOrRouterAtFault
    | "router" -> RouterAtFault
    | "modemOrLine" -> ModemOrLine(nullable path bool_ "homeBoxAnswered" json)
    | "isp" -> IspAtFault
    | _ -> Undetermined(nullable path (oneOf unclearReasons) "reason" json)

let private provider (path: string) (json: Json) =
    let json = object_ path json

    { Name = nullable path string_ "name" json
      Asn = nullable path number "asn" json }

let private legSetup (path: string) (json: Json) : LegSetup =
    let json = object_ path json

    { Leg = required path (oneOf legs) "leg" json
      Address = nullable path string_ "address" json
      AnsweredWhenHealthy = required path bool_ "answeredWhenHealthy" json }

let private legStat (path: string) (json: Json) : LegStat =
    let json = object_ path json

    { Leg = required path (oneOf legs) "leg" json
      MedianMs = nullable path number "medianMs" json
      LossPercent = nullable path number "lossPercent" json }

let private measure (path: string) (json: Json) =
    let json = object_ path json

    { WifiSignalDBm = nullable path number "wifiSignalDBm" json
      Legs = listOrEmpty path legStat "legs" json }

let private sample (path: string) (json: Json) =
    let cell (i: int) (value: Json) =
        match value with
        | JNull -> None
        | present -> Some(number $"{path}[{i}]" present)

    match json with
    | JArray [ offset; signal; router; homeBox; ispEdge; internet ] ->
        { Offset = number $"{path}[0]" offset
          SignalDBm = cell 1 signal
          RouterMs = cell 2 router
          HomeBoxMs = cell 3 homeBox
          IspEdgeMs = cell 4 ispEdge
          InternetMs = cell 5 internet }
    | _ -> raise (Invalid path)

let private hop (path: string) (json: Json) =
    let json = object_ path json

    { Ttl = required path number "ttl" json
      Address = nullable path string_ "address" json
      Ms = nullable path number "ms" json }

let private trace (path: string) (json: Json) =
    let json = object_ path json

    { At = required path instant "at" json
      Hops = listOrEmpty path hop "hops" json }

let private incident (path: string) (json: Json) =
    let json = object_ path json
    let series = listOrEmpty path sample "series" json

    if series.Length > maxSamples then
        raise (Invalid $"{path}.series")

    { StartedAt = required path instant "startedAt" json
      EndedAt = nullable path instant "endedAt" json
      Severity = required path (oneOf severities) "kind" json
      Culprit = required path culprit "culprit" json
      Link = nullable path (oneOf connections) "link" json
      LinkLost = nullable path bool_ "linkLost" json
      During = nullable path measure "during" json
      After = nullable path measure "after" json
      Series = series
      Traces = listOrEmpty path trace "traces" json }

let ofJson (json: Json) : Result<CallReport, string> =
    try
        let json = object_ "body" json

        if required "" number "schemaVersion" json <> schemaVersion then
            raise (Invalid "schemaVersion")

        Ok
            { App = required "" string_ "app" json
              AppVersion = required "" string_ "appVersion" json
              StartedAt = required "" instant "startedAt" json
              EndedAt = nullable "" instant "endedAt" json
              TimeZone = required "" timeZone "timeZone" json
              Connection = required "" (oneOf connections) "link" json
              Vpn = required "" bool_ "vpn" json
              Provider = nullable "" provider "provider" json
              Legs = required "" (list legSetup) "legs" json
              Incidents = required "" (list incident) "incidents" json }
    with Invalid path ->
        Error path

let parse (source: string) : Result<CallReport, string> =
    match Json.parse source with
    | Some json -> ofJson json
    | None -> Error "body"

let private instantJson (value: Instant) = JString(Time.iso value)

let private culpritJson (value: Culprit) =
    let kind name extra = JObject(("kind", JString name) :: extra)

    match value with
    | WifiAtFault -> kind "wifi" []
    | WifiOrRouterAtFault -> kind "wifiOrRouter" []
    | RouterAtFault -> kind "router" []
    | ModemOrLine answered -> kind "modemOrLine" [ "homeBoxAnswered", optional JBool answered ]
    | IspAtFault -> kind "isp" []
    | Undetermined reason -> kind "undetermined" [ "reason", optional (nameIn unclearReasons >> JString) reason ]

let private measureJson (value: Measure) =
    JObject
        [ "wifiSignalDBm", optional JNumber value.WifiSignalDBm
          "legs",
          JArray
              [ for stat in value.Legs ->
                    JObject
                        [ "leg", JString(nameIn legs stat.Leg)
                          "medianMs", optional JNumber stat.MedianMs
                          "lossPercent", optional JNumber stat.LossPercent ] ] ]

let private sampleJson (value: Sample) =
    JArray
        [ JNumber value.Offset
          optional JNumber value.SignalDBm
          optional JNumber value.RouterMs
          optional JNumber value.HomeBoxMs
          optional JNumber value.IspEdgeMs
          optional JNumber value.InternetMs ]

let private traceJson (value: Trace) =
    JObject
        [ "at", instantJson value.At
          "hops",
          JArray
              [ for hop in value.Hops ->
                    JObject
                        [ "ttl", JNumber hop.Ttl
                          "address", optional JString hop.Address
                          "ms", optional JNumber hop.Ms ] ] ]

let private incidentJson (value: Incident) =
    JObject
        [ "startedAt", instantJson value.StartedAt
          "endedAt", optional instantJson value.EndedAt
          "kind", JString(nameIn severities value.Severity)
          "culprit", culpritJson value.Culprit
          "link", optional (nameIn connections >> JString) value.Link
          "linkLost", optional JBool value.LinkLost
          "during", optional measureJson value.During
          "after", optional measureJson value.After
          "series", JArray(value.Series |> List.map sampleJson)
          "traces", JArray(value.Traces |> List.map traceJson) ]

let serialize (report: CallReport) : string =
    JObject
        [ "schemaVersion", JNumber schemaVersion
          "app", JString report.App
          "appVersion", JString report.AppVersion
          "startedAt", instantJson report.StartedAt
          "endedAt", optional instantJson report.EndedAt
          "timeZone", JString report.TimeZone
          "link", JString(nameIn connections report.Connection)
          "vpn", JBool report.Vpn
          "provider",
          report.Provider
          |> optional (fun provider ->
              JObject [ "name", optional JString provider.Name; "asn", optional JNumber provider.Asn ])
          "legs",
          JArray
              [ for leg in report.Legs ->
                    JObject
                        [ "leg", JString(nameIn legs leg.Leg)
                          "address", optional JString leg.Address
                          "answeredWhenHealthy", JBool leg.AnsweredWhenHealthy ] ]
          "incidents", JArray(report.Incidents |> List.map incidentJson) ]
    |> Json.serialize
