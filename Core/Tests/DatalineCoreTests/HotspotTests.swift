import Foundation
import Testing
@testable import DatalineCore

private let callStart = Date(timeIntervalSince1970: 1_796_220_000)

private func at(_ second: Int) -> Date { callStart.addingTimeInterval(Double(second)) }

private let home = PathMap(router: "192.168.1.1", homeBox: "192.168.100.1", ispEdge: .init(address: "198.51.100.1", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"])
private let phone = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: .init(address: "198.51.100.9", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"], isPhoneHotspot: true)

private struct Call {
    var watch: CallWatch
    var notes = CallNotes(timeZone: "UTC")
    var second = 0

    init(on path: PathMap) {
        watch = CallWatch(app: "us.zoom.xos", start: callStart, path: path)
    }

    mutating func play(_ seconds: Int, internet: Double? = 20, router: Double? = 4, link: LinkReading = .wifi(WiFiReading(signalDBm: -50))) {
        for _ in 0..<seconds {
            let lost = link == .disconnected
            let beat = Beat(
                time: at(second),
                link: link,
                route: .direct,
                router: Reply(milliseconds: lost ? nil : router),
                homeBox: watch.path.homeBox == nil ? .notProbed : Reply(milliseconds: lost ? nil : router),
                ispEdge: Reply(milliseconds: lost || internet == nil ? nil : 11),
                internet: [Reply(milliseconds: lost ? nil : internet), Reply(milliseconds: lost ? nil : internet)]
            )
            watch.add(beat)
            notes.add(beat)
            second += 1
        }
    }

    var culprits: [Culprit] { watch.incidents.map(\.culprit) }
}

private let onPhone = Culprit.undetermined(.phoneHotspot)

@Suite struct PhoneHotspotTests {
    @Test(arguments: [
        ("172.20.10.1", false, true),
        ("172.20.10.15", false, true),
        ("172.20.10.16", false, false),
        ("172.20.11.1", false, false),
        ("192.168.1.1", false, false),
        ("192.168.43.1", true, true),
        (nil, true, true),
        (nil, false, false),
    ] as [(String?, Bool, Bool)])
    func aHotspotIsAnExpensiveNetworkOrAnIPhonesAddresses(gateway: String?, expensive: Bool, hotspot: Bool) {
        #expect(PathMap.isPhoneHotspot(gateway: gateway, isExpensive: expensive) == hotspot)
    }

    @Test func aDropThatStartsOnAHotspotIsNeverPutOnTheHome() {
        var stalls = Call(on: phone)
        stalls.play(60)
        stalls.play(20, internet: nil)
        stalls.play(30)
        #expect(stalls.culprits == [onPhone])

        var vanishes = Call(on: phone)
        vanishes.play(60)
        vanishes.play(60, internet: nil, link: .disconnected)
        #expect(vanishes.culprits == [onPhone])
        #expect(vanishes.watch.incidents.map(\.linkLost) == [true])

        var fromTheStart = Call(on: phone)
        fromTheStart.play(20, internet: nil)
        #expect(fromTheStart.culprits == [onPhone])

        var slow = Call(on: phone)
        slow.play(60)
        slow.play(90, internet: 420)
        #expect(slow.culprits == [onPhone])
    }

    @Test func aHomeDropKeepsItsAnswerWhenSheMovesToTheHotspot() {
        var call = Call(on: home)
        call.play(60)
        call.play(20, internet: nil)
        let atHome = call.culprits
        call.play(5, internet: nil, link: .disconnected)
        call.watch.use(phone)
        call.play(30, internet: nil)
        #expect(call.culprits == atHome)
        #expect(atHome != [onPhone])
        call.play(30)
        #expect(call.culprits == atHome)
        #expect(!call.watch.hasOpenIncident)
    }

    @Test func aDropThatBeganAtHomeStaysThereWhenTheHotspotIsJoinedBeforeItOpens() {
        var call = Call(on: home)
        call.play(60)
        call.play(2, internet: nil)
        call.watch.use(phone)
        call.play(20, internet: nil)
        #expect(call.watch.incidents.count == 1)
        #expect(call.culprits != [onPhone])
        #expect(call.watch.incidents.first?.path.router == home.router)
    }

    @Test func aHotspotDropEndsWhenSheGoesHomeAndADownHomeGetsItsOwn() {
        var call = Call(on: phone)
        call.play(60)
        call.play(20, internet: nil)
        call.play(5, internet: nil, link: .disconnected)
        call.watch.use(home)
        call.play(30, internet: nil)
        #expect(call.culprits == [onPhone, .undetermined(.notEnoughEvidence)])
        #expect(call.watch.incidents.map(\.start) == [at(60), at(85)])
        #expect(call.watch.incidents.first?.end == at(84))
        #expect(call.watch.incidents.last?.path.router == home.router)
    }

    @Test(arguments: [0, 2, 4, 12])
    func theGapWhileSheSwitchesBackToAWorkingHomeIsNotADrop(seconds: Int) {
        var call = Call(on: phone)
        call.play(60)
        call.play(seconds, internet: nil, link: .disconnected)
        call.watch.use(home)
        call.play(30)
        #expect(call.culprits == [])
        #expect(!call.watch.hasOpenIncident)
    }

    @Test(arguments: [0, 2, 4, 12])
    func theGapWhileSheSwitchesBackToADownHomeIsNotTheHomesOrThePhones(seconds: Int) {
        var call = Call(on: phone)
        call.play(60)
        call.play(seconds, internet: nil, link: .disconnected)
        call.watch.use(home)
        call.play(30, internet: nil)
        #expect(call.culprits == [.undetermined(.notEnoughEvidence)])
        #expect(call.watch.incidents.first?.start == at(60 + seconds))
    }

    @Test func aHotspotGoneForLongerThanASwitchTakesStaysADrop() {
        var call = Call(on: phone)
        call.play(60)
        call.play(20, internet: nil, link: .disconnected)
        call.watch.use(home)
        call.play(30)
        #expect(call.culprits == [onPhone])
        #expect(call.watch.incidents.first?.end == at(79))
    }

    @Test func aDownHomeSaysNeverWorkedOnlyWhenNothingEverAnswered() {
        var call = Call(on: phone)
        call.play(60, internet: nil)
        call.watch.use(home)
        call.play(30, internet: nil)
        #expect(call.culprits == [onPhone, .undetermined(.noHealthyBaseline)])
    }

    @Test(arguments: [(false, true, Culprit.router), (true, false, .wifiOrRouter)])
    func theHomesCableOrWiFiIsReadFromHomeAndNotFromThePhone(phoneOnCable: Bool, homeOnCable: Bool, culprit: Culprit) {
        let wifi = LinkReading.wifi(WiFiReading(signalDBm: -50))
        var call = Call(on: phone)
        call.play(60, link: phoneOnCable ? .wired : wifi)
        call.watch.use(home)
        call.play(2, internet: nil, router: nil, link: homeOnCable ? .wired : wifi)
        call.play(20, internet: nil, link: .disconnected)
        #expect(call.culprits == [culprit])
        #expect(call.watch.incidents.first?.medium == (homeOnCable ? .wired : .wifi))
    }

    @Test func aSlowSpellAtHomeEndsWhenSheMovesToTheHotspot() {
        var call = Call(on: home)
        call.play(120)
        call.play(90, internet: 420)
        call.watch.use(phone)
        call.play(90, internet: 420)
        #expect(call.watch.incidents.map(\.kind) == [.degraded, .degraded])
        #expect(call.culprits.last == onPhone)
        #expect(call.culprits.first != onPhone)
        #expect(call.watch.incidents[0].end.map { $0 <= at(210) } == true)
    }

    @Test(arguments: [0, 2, 4, 12])
    func theGapWhileSheSwitchesToTheHotspotIsNotADrop(seconds: Int) {
        var call = Call(on: home)
        call.play(60)
        call.play(seconds, internet: nil, link: .disconnected)
        call.watch.use(phone)
        call.play(30)
        #expect(call.culprits == [])
        #expect(!call.watch.hasOpenIncident)
    }

    @Test func aLostSecondJustBeforeTheSwitchDoesNotMakeItADrop() {
        var call = Call(on: home)
        call.play(60)
        call.play(2, internet: nil)
        call.play(6, internet: nil, link: .disconnected)
        call.watch.use(phone)
        call.play(30)
        #expect(call.culprits == [])
    }

    @Test func anOutageThatHadBegunBeforeSheLeftStaysADrop() {
        var call = Call(on: home)
        call.play(60)
        call.play(3, internet: nil)
        call.play(6, internet: nil, link: .disconnected)
        call.watch.use(phone)
        call.play(30)
        #expect(call.watch.incidents.count == 1)
        #expect(call.culprits != [onPhone])
    }

    @Test func aHotspotThatIsSilentAfterTheSwitchIsAHotspotDrop() {
        var call = Call(on: home)
        call.play(60)
        call.play(5, internet: nil, link: .disconnected)
        call.watch.use(phone)
        call.play(20, internet: nil)
        #expect(call.culprits == [onPhone])
        #expect(call.watch.incidents.first?.start == at(65))
    }

    @Test func aHomeNetworkGoneForLongerThanASwitchTakesStaysADrop() {
        var call = Call(on: home)
        call.play(60)
        call.play(20, internet: nil, link: .disconnected)
        let before = call.culprits
        call.watch.use(phone)
        call.play(30)
        #expect(before.count == 1)
        #expect(call.culprits == before)
        #expect(before != [onPhone])
    }

    @Test func theReportsPathIsTheHomesWhenAnyDropWasAtHome() throws {
        var call = Call(on: phone)
        call.play(60)
        call.play(10, internet: nil)
        call.play(30)
        call.watch.use(home)
        call.play(60)
        call.play(20, internet: nil)
        call.play(30)
        let body = try CallReport.body(for: call.notes.annotate(call.watch.record), appVersion: "0.2.0")
        let report = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let legs = try #require(report["legs"] as? [[String: Any]])
        #expect(legs.first?["address"] as? String == home.router)
        let incidents = try #require(report["incidents"] as? [[String: Any]])
        let reasons = incidents.map { ($0["culprit"] as? [String: Any])?["reason"] as? String }
        #expect(reasons.first == "phoneHotspot")
        #expect(reasons.count == 2 && reasons.last != "phoneHotspot")
    }
}
