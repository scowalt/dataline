import Foundation
import Testing
@testable import DatalineCore

private let contractExample = """
{
  "schemaVersion": 1,
  "app": "zoom",
  "appVersion": "0.2.0",
  "startedAt": "2026-12-29T19:00:00Z",
  "endedAt": "2026-12-29T19:47:00Z",
  "timeZone": "America/New_York",
  "link": "wifi",
  "vpn": false,
  "provider": { "name": "Example ISP", "asn": 64500 },
  "legs": [
    { "leg": "router", "address": "192.168.1.1", "answeredWhenHealthy": true },
    { "leg": "homeBox", "address": "192.168.100.1", "answeredWhenHealthy": true },
    { "leg": "ispEdge", "address": "198.51.100.1", "answeredWhenHealthy": true },
    { "leg": "internet", "address": null, "answeredWhenHealthy": true }
  ],
  "incidents": [
    {
      "startedAt": "2026-12-29T19:14:08Z",
      "endedAt": "2026-12-29T19:15:41Z",
      "kind": "outage",
      "culprit": { "kind": "modemOrLine", "homeBoxAnswered": true, "reason": null },
      "link": "wifi",
      "linkLost": false,
      "during": { "wifiSignalDBm": -52, "legs": [{ "leg": "router", "medianMs": 4, "lossPercent": 0 }] },
      "after": { "wifiSignalDBm": -52, "legs": [] },
      "series": [[-30, -52, 4, 6, 11, 18]],
      "traces": [{ "at": "2026-12-29T19:14:20Z", "hops": [{ "ttl": 1, "address": "192.168.1.1", "ms": 4 }] }]
    }
  ]
}
"""

private func date(_ text: String) -> Date { try! Date.ISO8601FormatStyle().parse(text) }

private let edge = "198.51.100.1"
private let path = PathMap(
    router: "192.168.1.1",
    homeBox: "192.168.100.1",
    ispEdge: .init(address: edge, ttl: 2),
    internet: ["1.1.1.1", "8.8.8.8"],
    answeredWhileHealthy: [.router, .homeBox, .ispEdge, .internet]
)

private func beat(_ time: Date, up: Bool) -> Beat {
    Beat(
        time: time,
        link: .wifi(WiFiReading(signalDBm: -52)),
        route: .direct,
        router: .answered(milliseconds: 4.2),
        homeBox: up ? .answered(milliseconds: 6) : .answered(milliseconds: 6),
        ispEdge: up ? .answered(milliseconds: 11) : .silent,
        internet: up ? [.answered(milliseconds: 18), .answered(milliseconds: 24)] : [.silent, .silent]
    )
}

private func exampleRecord() -> CallRecord {
    let start = date("2026-12-29T19:14:08Z")
    let end = date("2026-12-29T19:15:41Z")
    let beats = stride(from: -30.0, through: 97, by: 1).map { offset in
        beat(start.addingTimeInterval(offset), up: offset < 0 || offset >= 93)
    }
    let trace = Trace(time: date("2026-12-29T19:14:20Z"), target: "1.1.1.1", hops: [TraceHop(ttl: 1, address: "192.168.1.1", milliseconds: 4)])
    let incident = Incident(kind: .outage, start: start, end: end, culprit: .modemOrLine(homeBoxAnswered: true), path: path, beats: beats, traces: [trace])
    return CallRecord(
        app: "us.zoom.xos",
        start: date("2026-12-29T19:00:00Z"),
        end: date("2026-12-29T19:47:00Z"),
        path: path,
        provider: Provider(name: "Example ISP", asn: 64500),
        incidents: [incident],
        stats: [],
        lastBeat: date("2026-12-29T19:47:00Z"),
        medium: .wifi,
        usedVPN: false,
        timeZone: "America/New_York",
        publicAddress: "203.0.113.200"
    )
}

private func object(_ data: Data) throws -> [String: Any] {
    try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}

private func report(_ record: CallRecord) throws -> [String: Any] {
    try object(CallReport.body(for: record, appVersion: "0.2.0"))
}

private func canonical(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
}

private func shape(_ value: Any) -> String {
    switch value {
    case let dictionary as [String: Any]:
        "{" + dictionary.keys.sorted().map { "\($0):\(shape(dictionary[$0]!))" }.joined(separator: ",") + "}"
    case let array as [Any]:
        "[" + (array.first.map(shape) ?? "") + "]"
    case is NSNull: "null"
    case is String: "string"
    default: "number"
    }
}

@Suite struct CallReportWireTests {
    @Test func matchesTheShapeOfTheContractExample() throws {
        let example = try object(Data(contractExample.utf8))
        var produced = try report(exampleRecord())
        var incident = try #require((produced["incidents"] as? [[String: Any]])?.first)
        var expected = try #require((example["incidents"] as? [[String: Any]])?.first)
        #expect(!(try #require(incident["after"] as? [String: Any])).isEmpty)
        incident["after"] = nil
        expected["after"] = nil
        #expect(shape(incident) == shape(expected))
        produced["incidents"] = nil
        var top = example
        top["incidents"] = nil
        #expect(try canonical(produced) == canonical(top))
    }

    @Test func measuresTheDropAndTheRecoveryFromItsBeats() throws {
        let incident = try #require((try report(exampleRecord())["incidents"] as? [[String: Any]])?.first)
        #expect(incident["startedAt"] as? String == "2026-12-29T19:14:08Z")
        #expect(incident["endedAt"] as? String == "2026-12-29T19:15:41Z")
        #expect(incident["kind"] as? String == "outage")
        #expect(try canonical(incident["during"]!) == #"{"legs":[{"leg":"router","lossPercent":0,"medianMs":4},{"leg":"homeBox","lossPercent":0,"medianMs":6},{"leg":"ispEdge","lossPercent":100,"medianMs":null},{"leg":"internet","lossPercent":100,"medianMs":null}],"wifiSignalDBm":-52}"#)
        #expect(try canonical(incident["after"]!).contains(#"{"leg":"ispEdge","lossPercent":0,"medianMs":11}"#))
        let series = try #require(incident["series"] as? [[Any]])
        #expect(series.count == 128)
        #expect(try canonical(series[0]) == "[-30,-52,4,6,11,18]")
        #expect(try canonical(series[30]) == "[0,-52,4,6,null,null]")
    }

    @Test(arguments: [
        (Culprit.wifi, #""wifi","reason":null"#, "null"),
        (.wifiOrRouter, #""wifiOrRouter","reason":null"#, "null"),
        (.router, #""router","reason":null"#, "null"),
        (.modemOrLine(homeBoxAnswered: true), #""modemOrLine","reason":null"#, "true"),
        (.modemOrLine(homeBoxAnswered: false), #""modemOrLine","reason":null"#, "false"),
        (.modemOrLine(homeBoxAnswered: nil), #""modemOrLine","reason":null"#, "null"),
        (.isp, #""isp","reason":null"#, "null"),
        (.undetermined(.noHealthyBaseline), #""undetermined","reason":"noHealthyBaseline""#, "null"),
        (.undetermined(.notEnoughEvidence), #""undetermined","reason":"notEnoughEvidence""#, "null"),
        (.undetermined(.routerNeverAnswered), #""undetermined","reason":"routerNeverAnswered""#, "null"),
        (.undetermined(.ispEdgeUnknown), #""undetermined","reason":"ispEdgeUnknown""#, "null"),
        (.undetermined(.vpn), #""undetermined","reason":"vpn""#, "null"),
        (.undetermined(.phoneHotspot), #""undetermined","reason":"phoneHotspot""#, "null"),
    ])
    func sendsEveryCulpritAsTheContractNamesIt(culprit: Culprit, kindAndReason: String, homeBoxAnswered: String) throws {
        var record = exampleRecord()
        record.incidents[0].culprit = culprit
        let incident = try #require((try report(record)["incidents"] as? [[String: Any]])?.first)
        #expect(try canonical(incident["culprit"]!) == #"{"homeBoxAnswered":\#(homeBoxAnswered),"kind":\#(kindAndReason)}"#)
    }

    @Test func anOpenCallSendsNullEndsAndNoAfter() throws {
        var record = exampleRecord()
        record.end = nil
        record.incidents[0].end = nil
        record.medium = nil
        record.provider = nil
        let sent = try report(record)
        #expect(sent["endedAt"] is NSNull)
        #expect(sent["provider"] is NSNull)
        #expect(sent["link"] as? String == "other")
        let incident = try #require((sent["incidents"] as? [[String: Any]])?.first)
        #expect(incident["endedAt"] is NSNull)
        #expect(incident["after"] is NSNull)
    }

    @Test func legsComeFromTheNetworkThatFailed() throws {
        var record = exampleRecord()
        record.path = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1"], answeredWhileHealthy: [.router, .internet])
        let legs = try #require(try report(record)["legs"] as? [[String: Any]])
        #expect(legs.first?["address"] as? String == "192.168.1.1")
    }
}

@Suite struct CallReportLinkLostTests {
    private let start = date("2026-12-29T19:00:00Z")
    private let cable = LinkReading.wired
    private let wifi = LinkReading.wifi(WiFiReading(signalDBm: -52))

    private struct Phase {
        var link: LinkReading
        var internet: Double?
        var router: Double? = 4
        var seconds: Int
    }

    private func call(_ phases: [Phase], then path2: PathMap? = nil) -> CallRecord {
        var watch = CallWatch(app: "us.zoom.xos", start: start, path: path)
        var notes = CallNotes(timeZone: "UTC")
        var second = 0
        for phase in phases {
            for _ in 0..<phase.seconds {
                let lost = phase.link == .disconnected
                let beat = Beat(
                    time: start.addingTimeInterval(Double(second)),
                    link: phase.link,
                    route: .direct,
                    router: Reply(milliseconds: lost ? nil : phase.router),
                    homeBox: Reply(milliseconds: lost || phase.router == nil ? nil : 6),
                    ispEdge: Reply(milliseconds: lost || phase.internet == nil ? nil : 11),
                    internet: [Reply(milliseconds: phase.internet)]
                )
                watch.add(beat)
                notes.add(beat)
                second += 1
            }
        }
        return notes.annotate(watch.record)
    }

    @Test func eachIncidentCarriesItsOwnConnection() throws {
        func links(_ record: CallRecord) throws -> [String?] {
            try #require(try report(record)["incidents"] as? [[String: Any]]).map { $0["link"] as? String }
        }
        let moved = call([healthy(cable), healthy(wifi), Phase(link: wifi, internet: nil, seconds: 20)])
        #expect(try report(moved)["link"] as? String == "wired")
        #expect(try links(moved) == ["wifi"])
        let never = call([gone(seconds: 20)])
        #expect(try links(never) == [nil])
        #expect(try #require(try report(never)["incidents"] as? [[String: Any]]).first?["link"] is NSNull)
    }

    private func sent(_ record: CallRecord) throws -> [(kind: String, culprit: String, linkLost: Bool?)] {
        try #require(try report(record)["incidents"] as? [[String: Any]]).map {
            ($0["kind"] as? String ?? "", ($0["culprit"] as? [String: Any])?["kind"] as? String ?? "", $0["linkLost"] as? Bool)
        }
    }

    private func healthy(_ link: LinkReading, seconds: Int = 30) -> Phase { Phase(link: link, internet: 20, seconds: seconds) }
    private func gone(seconds: Int) -> Phase { Phase(link: .disconnected, internet: nil, seconds: seconds) }

    @Test func aConnectionThatVanishesFirstIsLost() throws {
        let found = try sent(call([healthy(wifi), gone(seconds: 20), healthy(wifi)]))
        #expect(found.map(\.culprit) == ["wifiOrRouter"])
        #expect(found.map(\.linkLost) == [true])
    }

    @Test func aRouterThatGoesQuietWhileConnectedIsNotALostLink() throws {
        let quiet = Phase(link: wifi, internet: nil, router: nil, seconds: 20)
        let found = try sent(call([healthy(wifi), quiet, healthy(wifi)]))
        #expect(found.map(\.culprit) == ["wifiOrRouter"])
        #expect(found.map(\.linkLost) == [false])
    }

    @Test func switchingToAHotspotLaterDoesNotMakeItLost() throws {
        let down = Phase(link: wifi, internet: nil, seconds: 10)
        let found = try sent(call([healthy(wifi), down, gone(seconds: 8), healthy(wifi)]))
        #expect(found.map(\.linkLost) == [false])
    }

    @Test func repeatedShortDisconnectsAreLostLinksAndSlownessWithABlipIsNot() throws {
        let blips = Array(repeating: [healthy(wifi, seconds: 7), gone(seconds: 1)], count: 7).flatMap(\.self)
        let repeated = try sent(call([healthy(wifi, seconds: 40)] + blips + [healthy(wifi, seconds: 90)]))
        #expect(repeated.map(\.kind) == ["degraded"])
        #expect(repeated.map(\.linkLost) == [true])
        let slow = Phase(link: wifi, internet: 420, seconds: 60)
        let slowness = try sent(call([healthy(wifi), slow, gone(seconds: 2), slow, healthy(wifi, seconds: 90)]))
        #expect(slowness.map(\.kind) == ["degraded"])
        #expect(slowness.map(\.linkLost) == [false])
    }

    @Test func aLostCableTellsHerToCheckTheCableFirst() throws {
        let record = call([healthy(cable), gone(seconds: 20)])
        #expect(try sent(record).map(\.culprit) == ["router"])
        #expect(try sent(record).map(\.linkLost) == [true])
        var open = record
        open.end = nil
        guard case .during(let drop) = CallScreen(call: open, report: .waiting) else { Issue.record("expected a drop"); return }
        #expect(drop.explanation == "Your Mac lost its wired connection.")
        #expect(drop.firstStep == "Check the network cable first: unplug it, plug it back in, and see that your router has power.")
        #expect(drop.hotspotStep.hasPrefix("Still stuck? "))
        var closed = record
        closed.closeAtLastBeat()
        guard case .after(let summary, _) = CallScreen(call: closed, report: .sent) else { Issue.record("expected a summary"); return }
        #expect(summary.cause == "Your Mac lost its wired connection, so check the cable first.")
    }

    @Test func aRouterThatStopsAnsweringOnACableIsNotABadCable() throws {
        let quiet = Phase(link: cable, internet: nil, router: nil, seconds: 20)
        var open = call([healthy(cable), quiet])
        open.end = nil
        guard case .during(let drop) = CallScreen(call: open, report: .waiting) else { Issue.record("expected a drop"); return }
        #expect(drop.explanation == "Your router stopped answering.")
        #expect(drop.firstStep == nil)
    }
}

@Suite struct CallReportLimitTests {
    private func longOutage(hours: Int) -> CallRecord {
        var record = exampleRecord()
        let start = record.start
        let seconds = hours * 3600
        record.incidents[0].start = start
        record.incidents[0].end = start.addingTimeInterval(Double(seconds))
        record.incidents[0].beats = (-30...(seconds + 5)).map { beat(start.addingTimeInterval(Double($0)), up: $0 < 0 || $0 >= seconds) }
        record.incidents[0].traces = (0..<seconds / 15).map { index in
            Trace(time: start.addingTimeInterval(Double(index * 15)), target: "1.1.1.1", hops: (1...8).map { TraceHop(ttl: $0, address: "198.51.100.200", milliseconds: 123.4) })
        }
        record.end = start.addingTimeInterval(Double(seconds + 600))
        return record
    }

    @Test func aThreeHourOutageFitsTheServersLimits() throws {
        let data = try CallReport.body(for: longOutage(hours: 3), appVersion: "0.2.0")
        #expect(data.count < CallReport.maximumBytes)
        let incident = try #require((try object(data)["incidents"] as? [[String: Any]])?.first)
        let series = try #require(incident["series"] as? [[Any]])
        #expect(series.count <= 180)
        #expect(series.count >= 176)
        let offsets = series.compactMap { $0.first as? Int }
        #expect(offsets.first == -30)
        #expect(offsets.contains(0))
        #expect(offsets.contains(10799))
        #expect(offsets.last == 10805)
        #expect(offsets == offsets.sorted())
        let traces = try #require(incident["traces"] as? [[String: Any]])
        #expect(traces.count == 4)
        #expect(traces.first?["at"] as? String == "2026-12-29T19:00:00Z")
    }

    @Test(arguments: [40, 200, 1500])
    func manyDropsStillFit(count: Int) throws {
        var record = longOutage(hours: 1)
        let one = record.incidents[0]
        record.incidents = (0..<count).map { index in
            var drop = one
            drop.start = record.start.addingTimeInterval(Double(index * 100))
            drop.end = drop.start.addingTimeInterval(Double(10 + index % 50))
            drop.beats = (-30...60).map { beat(drop.start.addingTimeInterval(Double($0)), up: $0 < 0) }
            drop.traces = Array(one.traces.prefix(4))
            return drop
        }
        let data = try CallReport.body(for: record, appVersion: "0.2.0")
        #expect(data.count < CallReport.maximumBytes)
        let incidents = try #require(try object(data)["incidents"] as? [[String: Any]])
        #expect(!incidents.isEmpty)
        if count <= 200 { #expect(incidents.count == count) }
        let starts = incidents.compactMap { $0["startedAt"] as? String }
        #expect(starts == starts.sorted())
    }
}

@Suite struct CallReportPrivacyTests {
    @Test(arguments: [nil, "2001:db8::7", "", "999.1.1.1", "203.0.113"] as [String?])
    func withoutThePublicIPv4NoPublicAddressIsSent(known: String?) throws {
        var record = exampleRecord()
        record.publicAddress = known
        let local = ["10.1.2.3", "172.16.0.1", "172.31.255.1", "100.64.0.1", "100.127.0.1", "169.254.1.1", "192.168.7.1"]
        let public_ = ["198.51.100.1", "172.32.0.1", "100.128.0.1", "1.1.1.1", "8.8.8.8", "203.0.113.77", "2001:db8::1"]
        record.incidents[0].traces[0].hops = (local + public_).enumerated().map { TraceHop(ttl: $0.offset + 1, address: $0.element, milliseconds: 1) }
        let sent = try report(record)
        let incident = try #require((sent["incidents"] as? [[String: Any]])?.first)
        let hops = try #require((incident["traces"] as? [[String: Any]])?.first?["hops"] as? [[String: Any]])
        #expect(hops.compactMap { $0["address"] as? String } == local)
        let legs = try #require(sent["legs"] as? [[String: Any]])
        #expect(legs.compactMap { $0["address"] as? String } == ["192.168.1.1", "192.168.100.1"])
        #expect(!String(decoding: try CallReport.body(for: record, appVersion: "0.2.0"), as: UTF8.self).contains("198.51.100.1"))
    }

    @Test func theRecordKeepsNoCityAndForgetsThePublicAddressAfterANetworkChange() {
        var record = exampleRecord()
        record.provider = Provider(name: "Example ISP", asn: 64500, city: "Springfield")
        var notes = CallNotes(timeZone: "UTC")
        notes.publicAddress = "203.0.113.77"
        #expect(notes.annotate(record).provider == Provider(name: "Example ISP", asn: 64500))
        #expect(notes.annotate(record).publicAddress == "203.0.113.77")
        notes.changeNetwork()
        notes.publicAddress = "203.0.113.99"
        #expect(notes.annotate(record).publicAddress == nil)
    }

    @Test func thePublicAddressIsReadFromTheProviderLookupSoItCanBeHidden() {
        let meta = Data(#"{"asn":64500,"asOrganization":"Example ISP","clientIp":"203.0.113.77"}"#.utf8)
        #expect(Provider.clientAddress(cloudflareMeta: meta) == "203.0.113.77")
        #expect(Provider.clientAddress(cloudflareMeta: Data("{}".utf8)) == nil)
    }

    @Test func nothingOnTheNeverSentListIsEncoded() throws {
        let publicAddress = "203.0.113.77"
        var record = exampleRecord()
        record.app = "us.zoom.xos meeting 912 3456 7890 with A Participant"
        record.publicAddress = publicAddress
        record.provider = Provider(
            name: "Example ISP",
            asn: 64500,
            city: "Springfield",
            shortName: "Example",
            website: URL(string: "https://home.example/CoffeeShopWiFi"),
            logo: Data("logo-bytes".utf8)
        )
        let exposed = PathMap(
            router: publicAddress,
            homeBox: publicAddress,
            ispEdge: .init(address: publicAddress, ttl: 2),
            internet: ["1.1.1.1"],
            answeredWhileHealthy: [.router]
        )
        record.path = exposed
        record.incidents[0].path = exposed
        record.incidents[0].traces[0].hops.append(TraceHop(ttl: 2, address: publicAddress, milliseconds: 9))
        let local = String(decoding: try CallRecord.encoder().encode(record), as: UTF8.self)
        let sent = String(decoding: try CallReport.body(for: record, appVersion: "0.2.0"), as: UTF8.self)
        for secret in [publicAddress, "Springfield", "CoffeeShopWiFi", "912 3456 7890", "A Participant"] {
            #expect(local.contains(secret), "the record should contain \(secret)")
            #expect(!sent.contains(secret), "the report contains \(secret)")
        }
        #expect(!sent.contains(Data("logo-bytes".utf8).base64EncodedString()))
        let keys = try object(Data(sent.utf8)).keys.sorted()
        #expect(keys == ["app", "appVersion", "endedAt", "incidents", "legs", "link", "provider", "schemaVersion", "startedAt", "timeZone", "vpn"])
    }
}

@Suite struct CallRecordRecoveryTests {
    private let start = date("2026-12-29T19:00:00Z")

    private func call(_ beats: [Beat]) -> CallRecord {
        var watch = CallWatch(app: "us.zoom.xos", start: start, path: path)
        var notes = CallNotes(timeZone: "America/New_York")
        for beat in beats {
            watch.add(beat)
            notes.add(beat)
        }
        return notes.annotate(watch.record)
    }

    private func beats(_ range: Range<Int>, up: Bool) -> [Beat] {
        range.map { beat(start.addingTimeInterval(Double($0)), up: up) }
    }

    @Test func aRecordLeftOpenClosesAtItsLastBeat() {
        var record = call(beats(0..<30, up: true) + beats(30..<40, up: false))
        let lastBeat = start.addingTimeInterval(39)
        #expect(record.end == nil)
        #expect(record.lastBeat == lastBeat)
        record.closeAtLastBeat()
        #expect(record.end == lastBeat)
        #expect(record.incidents.map(\.end) == [lastBeat])
        record.closeAtLastBeat()
        #expect(record.end == lastBeat)
    }

    @Test func theRecordSaysHowTheMacWasConnected() {
        var lost = beats(0..<2, up: true)
        for index in lost.indices { lost[index].link = .disconnected }
        var cable = beats(2..<4, up: true)
        for index in cable.indices { cable[index].link = .wired }
        #expect(call(lost + cable).medium == .wired)
        #expect(call(lost + cable).usedVPN == false)
        var tunnelled = beats(4..<5, up: true)
        tunnelled[0].route = .vpn
        #expect(call(lost + cable + tunnelled).usedVPN == true)
    }
}
