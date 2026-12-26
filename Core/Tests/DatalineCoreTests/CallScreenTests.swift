import Foundation
import Testing
@testable import DatalineCore

private let routerBroken = [ChainLink(.device, .ok), ChainLink(.router, .broken), ChainLink(.internet, .unchecked)]
private let pastRouterBroken = [ChainLink(.device, .ok), ChainLink(.router, .ok), ChainLink(.internet, .broken)]
private let somewhereBroken = [ChainLink(.device, .ok), ChainLink(.router, .unchecked), ChainLink(.internet, .broken)]

private let callStart = Date(timeIntervalSince1970: 1_796_220_000)

private func at(_ second: Int) -> Date { callStart.addingTimeInterval(Double(second)) }

struct Wording: Sendable, CustomTestStringConvertible {
    var name: String
    var culprit: Culprit
    var link: Medium? = .wifi
    var linkLost: Bool? = false
    var weak: Bool? = false
    var outage: String
    var degraded: String
    var recovery: Fix?
    var chain: [ChainLink]
    var after: String

    var testDescription: String { name }

    func drop(_ kind: Incident.Kind) -> Drop {
        Drop(kind: kind, culprit: culprit, start: at(100), link: link, linkLost: linkLost, signalWasWeak: weak)
    }
}

private let hotspot = "Turn on Personal Hotspot on your iPhone, then choose it in Wi‑Fi settings."
private let fallback = "Still stuck? \(hotspot)"
private let moveCloser = Fix("Move closer to your router", fallback)
private let checkCable = Fix("Reconnect your network cable", "Unplug it and plug it back in. Check that your router has power. \(fallback)")
private let whileRestarting = Fix("Try your phone's hotspot", "\(hotspot) Once you're back on Zoom, check that your router has power and give it a few minutes.")
private let switchHome = "If your home Wi‑Fi works again, switch back to it in Wi‑Fi settings."
private let pastOnWiFi = "Your router answers, but the internet past it doesn't."
private let slowPast = "Your router answers, but the internet past it is too slow."
private let pastRouter = "The trouble looks to be past your router."

private let wordings = [
    Wording(
        name: "weak Wi-Fi",
        culprit: .wifi,
        weak: true,
        outage: "Your Wi‑Fi signal got too weak.",
        degraded: "Your Wi‑Fi signal is too weak for video here.",
        recovery: moveCloser,
        chain: routerBroken,
        after: "Your Wi‑Fi signal was too weak."
    ),
    Wording(
        name: "Wi-Fi interference",
        culprit: .wifi,
        outage: "Interference may have interrupted your Wi‑Fi.",
        degraded: "Interference may be slowing down your Wi‑Fi.",
        recovery: moveCloser,
        chain: routerBroken,
        after: "Your Wi‑Fi had interference."
    ),
    Wording(
        name: "Wi-Fi trouble with no signal reading",
        culprit: .wifi,
        weak: nil,
        outage: "Interference may have interrupted your Wi‑Fi.",
        degraded: "Interference may be slowing down your Wi‑Fi.",
        recovery: moveCloser,
        chain: routerBroken,
        after: "Your Wi‑Fi had interference."
    ),
    Wording(
        name: "lost on a strong signal",
        culprit: .wifiOrRouter,
        linkLost: true,
        outage: "Your Mac lost its Wi‑Fi although the signal was strong. Your router may be restarting, or the Wi‑Fi itself failed.",
        degraded: "Your Mac keeps losing its Wi‑Fi although the signal is strong. It may be your router, or the Wi‑Fi itself.",
        chain: routerBroken,
        after: "Your Mac lost its Wi‑Fi although the signal was strong, so it was your router or the Wi‑Fi itself."
    ),
    Wording(
        name: "lost where the signal is weak",
        culprit: .wifiOrRouter,
        linkLost: true,
        weak: true,
        outage: "Your Mac lost its Wi‑Fi where the signal is weak. It may be your router, or the weak signal.",
        degraded: "Your Mac lost its Wi‑Fi where the signal is weak. It may be your router, or the weak signal.",
        recovery: moveCloser,
        chain: routerBroken,
        after: "Your Mac lost its Wi‑Fi where the signal is weak, so it was your router or the weak signal."
    ),
    Wording(
        name: "router or Wi-Fi while connected",
        culprit: .wifiOrRouter,
        outage: "Your Mac was still on Wi‑Fi when nothing got through your router. It may be the router or the Wi‑Fi.",
        degraded: "Your Mac was on Wi‑Fi, but getting through your router was unreliable. It may be the router or the Wi‑Fi.",
        chain: routerBroken,
        after: "Your Mac stayed on Wi‑Fi but couldn't get through your router, so it was your router or the Wi‑Fi itself."
    ),
    Wording(
        name: "router whose Wi-Fi network disappeared",
        culprit: .router,
        linkLost: true,
        outage: "Your router seems to have restarted or lost power.",
        degraded: "Your router seems to have restarted or lost power.",
        recovery: whileRestarting,
        chain: routerBroken,
        after: "Your router seems to have restarted or lost power."
    ),
    Wording(
        name: "router on Wi-Fi after some seconds of silence",
        culprit: .router,
        outage: "Your router seems to have restarted or lost power.",
        degraded: "Your router seems to have restarted or lost power.",
        recovery: whileRestarting,
        chain: routerBroken,
        after: "Your router seems to have restarted or lost power."
    ),
    Wording(
        name: "router on no known connection",
        culprit: .router,
        link: nil,
        linkLost: true,
        outage: "Your router stopped answering.",
        degraded: "Your router is answering too slowly.",
        chain: routerBroken,
        after: "The trouble was at your router."
    ),
    Wording(
        name: "router that stays on the cable",
        culprit: .router,
        link: .wired,
        outage: "Your router stopped answering.",
        degraded: "Your router is answering too slowly.",
        chain: routerBroken,
        after: "The trouble was at your router."
    ),
    Wording(
        name: "cable or router, not known which",
        culprit: .router,
        link: .wired,
        linkLost: nil,
        weak: nil,
        outage: "The trouble may be with your network cable or router.",
        degraded: "The trouble may be with your network cable or router.",
        recovery: checkCable,
        chain: routerBroken,
        after: "Your Mac lost its wired connection, so check the cable first."
    ),
    Wording(
        name: "lost cable",
        culprit: .router,
        link: .wired,
        linkLost: true,
        weak: nil,
        outage: "Your Mac lost its wired connection.",
        degraded: "Your Mac keeps losing its wired connection.",
        recovery: checkCable,
        chain: routerBroken,
        after: "Your Mac lost its wired connection, so check the cable first."
    ),
    Wording(name: "modem answered", culprit: .modemOrLine(homeBoxAnswered: true), outage: pastOnWiFi, degraded: slowPast, chain: pastRouterBroken, after: pastRouter),
    Wording(name: "modem silent on a cable", culprit: .modemOrLine(homeBoxAnswered: false), link: .wired, outage: pastOnWiFi, degraded: slowPast, chain: pastRouterBroken, after: pastRouter),
    Wording(name: "no modem page", culprit: .modemOrLine(homeBoxAnswered: nil), outage: pastOnWiFi, degraded: slowPast, chain: pastRouterBroken, after: pastRouter),
    Wording(name: "no modem page on a cable", culprit: .modemOrLine(homeBoxAnswered: nil), link: .wired, outage: pastOnWiFi, degraded: slowPast, chain: pastRouterBroken, after: pastRouter),
    Wording(name: "provider", culprit: .isp, outage: pastOnWiFi, degraded: slowPast, chain: pastRouterBroken, after: pastRouter),
    Wording(name: "provider on a cable", culprit: .isp, link: .wired, outage: pastOnWiFi, degraded: slowPast, chain: pastRouterBroken, after: pastRouter),
    Wording(
        name: "not enough to say",
        culprit: .undetermined(.notEnoughEvidence),
        outage: "dataline can't tell yet where the trouble is.",
        degraded: "dataline can't tell yet where the trouble is.",
        chain: somewhereBroken,
        after: "The drop was too short or the signs too mixed for dataline to tell where it was."
    ),
    Wording(
        name: "never worked",
        culprit: .undetermined(.noHealthyBaseline),
        outage: "The internet hasn't worked since this call started, so dataline can't tell where it stops.",
        degraded: "The internet hasn't worked since this call started, so dataline can't tell where it stops.",
        chain: somewhereBroken,
        after: "The internet never worked during the call, so dataline couldn't tell where it stopped."
    ),
    Wording(
        name: "router never answers",
        culprit: .undetermined(.routerNeverAnswered),
        outage: "Your router never answers dataline's checks, so dataline can't tell where the trouble is.",
        degraded: "Your router never answers dataline's checks, so dataline can't tell where the trouble is.",
        chain: somewhereBroken,
        after: "Your router doesn't answer dataline's checks, so dataline couldn't tell where the trouble was."
    ),
    Wording(
        name: "provider's first machine unknown",
        culprit: .undetermined(.ispEdgeUnknown),
        outage: "Your router answers, but dataline can't tell where past it the trouble is.",
        degraded: "Your router answers, but dataline can't tell where past it the trouble is.",
        chain: pastRouterBroken,
        after: "dataline couldn't tell where past your router the trouble was."
    ),
    Wording(
        name: "phone's hotspot",
        culprit: .undetermined(.phoneHotspot),
        outage: "Your phone's connection is the trouble: nothing is getting through your hotspot.",
        degraded: "Your phone's connection is the trouble: it's too slow for video.",
        recovery: Fix("Move your phone to a spot with better reception", switchHome),
        chain: [ChainLink(.device, .ok), ChainLink(.internet, .broken)],
        after: "You were on your phone's hotspot, so your phone's connection was the trouble."
    ),
    Wording(
        name: "VPN",
        culprit: .undetermined(.vpn),
        outage: "A VPN hides the path, so dataline can't tell where the trouble is.",
        degraded: "A VPN hides the path, so dataline can't tell where the trouble is.",
        recovery: Fix("Try Zoom without your VPN", "If you're allowed to disconnect, turn off your VPN. \(fallback)"),
        chain: somewhereBroken,
        after: "A VPN hid the path, so dataline couldn't tell where the trouble was."
    ),
]

private func record(_ drops: [(Incident.Kind, Culprit, start: Int, end: Int?)], end: Int?) -> CallRecord {
    let path = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1"])
    var record = CallWatch(app: "us.zoom.xos", start: callStart, path: path).record
    record.end = end.map(at)
    record.medium = .wifi
    record.incidents = drops.map {
        Incident(kind: $0.0, start: at($0.start), end: $0.end.map(at), culprit: $0.1, path: path, beats: [], traces: [])
    }
    return record
}

@Suite struct CallScreenTests {
    @Test(arguments: wordings)
    func duringADrop(wording: Wording) {
        for (kind, explanation) in [(Incident.Kind.outage, wording.outage), (.degraded, wording.degraded)] {
            let drop = wording.drop(kind)
            #expect(drop.explanation == explanation)
            let standard = kind == .outage ? Fix("Try your phone's hotspot", hotspot) : Fix("Pause big downloads and backups", fallback)
            #expect(drop.recovery == wording.recovery ?? standard)
            #expect(drop.chain == wording.chain)
            #expect(drop.headline(at: at(140)) == (kind == .outage ? "Your internet dropped 40 seconds ago" : "Your internet got too slow for video 40 seconds ago"))
        }
    }

    @Test(arguments: wordings)
    func afterTheCall(wording: Wording) {
        #expect(CallSummary(start: at(0), end: at(600), rows: [], drops: [wording.drop(.outage)]).cause == wording.after)
    }

    @Test func aRecordBecomesAScreen() {
        guard case .during(let drop) = CallScreen(call: record([(.outage, .isp, 100, nil)], end: nil), report: .waiting) else { Issue.record("expected a drop"); return }
        #expect(drop.culprit == .isp)
        #expect(drop.start == at(100))
        guard case .after(let summary, .sent) = CallScreen(call: record([(.outage, .isp, 100, 193)], end: 600), report: .sent) else { Issue.record("expected a summary"); return }
        #expect(summary.headline == "Your internet dropped once")
        #expect(summary.rows.map(\.duration) == ["1 min 33 s"])
        #expect(summary.rows.map(\.label) == ["No internet"])
    }

    @Test func severalDropsAreCountedAndListed() {
        let call = record([(.outage, .isp, 100, 193), (.degraded, .modemOrLine(homeBoxAnswered: true), 300, 405)], end: 600)
        guard case .after(let summary, _) = CallScreen(call: call, report: .waiting) else { Issue.record("expected a summary"); return }
        #expect(summary.headline == "Your internet had trouble twice")
        #expect(summary.cause == "The trouble looks to be past your router.")
        #expect(summary.rows.map(\.label) == ["No internet", "Too slow for video"])
        let mixed = record([(.outage, .isp, 100, 193), (.outage, .wifi, 300, 301), (.outage, .router, 400, nil)], end: 7600)
        guard case .after(let other, _) = CallScreen(call: mixed, report: .waiting) else { Issue.record("expected a summary"); return }
        #expect(other.headline == "Your internet dropped 3 times")
        #expect(other.cause == "It didn't have the same cause every time.")
        #expect(other.rows.map(\.duration) == ["1 min 33 s", "1 s", "2 h"])
        let partly = record([(.outage, .isp, 100, 193), (.outage, .undetermined(.notEnoughEvidence), 300, 304)], end: 600)
        guard case .after(let some, _) = CallScreen(call: partly, report: .sent) else { Issue.record("expected a summary"); return }
        #expect(some.cause == "dataline couldn't tell the cause of every drop.")
        let slow = record([(.degraded, .isp, 100, 160), (.degraded, .isp, 300, 3900)], end: 4000)
        guard case .after(let degraded, _) = CallScreen(call: slow, report: .sent) else { Issue.record("expected a summary"); return }
        #expect(degraded.headline == "Your internet got too slow for video twice")
        #expect(degraded.rows.map(\.duration) == ["1 min", "1 h"])
    }

    @Test(arguments: [Culprit.isp, .wifi, .wifiOrRouter, .router, .modemOrLine(homeBoxAnswered: true), .undetermined(.notEnoughEvidence)])
    func aHomeDropSeenFromTheHotspotNeverSaysToTurnItOn(culprit: Culprit) {
        for kind in [Incident.Kind.outage, .degraded] {
            var call = record([(kind, culprit, 100, nil)], end: nil)
            call.path.isPhoneHotspot = true
            guard case .during(let drop) = CallScreen(call: call, report: .waiting) else { Issue.record("expected a drop"); return }
            let title = kind == .outage ? "Give Zoom a moment to reconnect" : "Check Zoom on your hotspot"
            let trouble = kind == .outage ? "dropped" : "was too slow"
            #expect(drop.explanation == "Your home internet \(trouble). You're on your phone's hotspot now.")
            #expect(drop.recovery == Fix(title, "If the call still cuts out, move your phone to a spot with better reception. \(switchHome)"))
            #expect(drop.culprit == culprit)
        }
    }

    @Test func missingWiFiReadingsDontImplyAStrongSignal() {
        let lost = Drop(kind: .outage, culprit: .wifiOrRouter, start: at(100), linkLost: true, signalWasWeak: nil)
        #expect(lost.explanation == "Your Mac lost its Wi‑Fi. It may be your router or the Wi‑Fi signal.")
        let unknown = Drop(kind: .outage, culprit: .wifiOrRouter, start: at(100), link: nil, linkLost: nil, signalWasWeak: nil)
        #expect(unknown.explanation == "dataline can't tell whether the trouble is with your Wi‑Fi or your router.")
    }

    @Test func aHomeDropKeepsItsCauseBesideAHotspotDrop() {
        let both = record([(.outage, .isp, 100, 193), (.outage, .undetermined(.phoneHotspot), 300, 312)], end: 600)
        guard case .after(let summary, _) = CallScreen(call: both, report: .sent) else { Issue.record("expected a summary"); return }
        #expect(summary.cause == "The trouble looks to be past your router. On your phone's hotspot, your phone's connection was the trouble.")
        let only = record([(.outage, .undetermined(.phoneHotspot), 100, 193), (.degraded, .undetermined(.phoneHotspot), 300, 405)], end: 600)
        guard case .after(let phone, _) = CallScreen(call: only, report: .sent) else { Issue.record("expected a summary"); return }
        #expect(phone.cause == "You were on your phone's hotspot, so your phone's connection was the trouble.")
    }

    @Test func onlyAnAcceptedReportIsSaidToHaveArrived() {
        #expect(ReportStatus.sent.sentence(sharingWith: "Sam") == "Sam has the report and will help with what to try.")
        for status in [ReportStatus.waiting, .rejected, .linkRefused, .sharingOff] {
            #expect(!status.sentence(sharingWith: "Sam").contains("has the report"))
        }
    }

    @Test func aCallWithoutTroubleShowsNothing() {
        #expect(CallScreen(call: record([], end: nil), report: .waiting) == nil)
        #expect(CallScreen(call: record([], end: 600), report: .sent) == nil)
        #expect(CallScreen(call: record([(.outage, .isp, 100, 130)], end: nil), report: .waiting) == nil)
    }

    @Test func howLongAgo() {
        #expect([0, 5, 59, 60, 125, 3600, 7300].map { Drop.ago($0) } == ["just now", "5 seconds ago", "59 seconds ago", "1 minute ago", "2 minutes ago", "1 hour ago", "2 hours ago"])
    }

    private func named(_ name: String) -> String {
        wordings.first { $0.name == name }!.outage
    }

    @Test(arguments: CallSample.allCases)
    func everySampleShowsWhatItIsNamedFor(sample: CallSample) {
        let during = sample.live.flatMap { CallScreen(call: $0, report: .waiting) }
        let expected: [CallSample: String] = [
            .wifiWeak: "Your Wi‑Fi signal got too weak.",
            .wifiInterference: named("Wi-Fi interference"),
            .wifiOrRouter: named("lost on a strong signal"),
            .wifiOrRouterConnected: named("router or Wi-Fi while connected"),
            .routerRestart: "Your router seems to have restarted or lost power.",
            .routerOnCable: "Your router stopped answering.",
            .cableLost: "Your Mac lost its wired connection.",
            .phoneHotspot: named("phone's hotspot"),
            .movedToHotspot: "Your home internet dropped. You're on your phone's hotspot now.",
            .cantTellYet: "dataline can't tell yet where the trouble is.",
        ]
        guard let text = expected[sample] else { return }
        guard case .during(let drop) = during else { Issue.record("expected a drop"); return }
        #expect(drop.explanation == text)
    }
}

@Suite struct SteadyDropTests {
    private func drop(_ culprit: Culprit, start: Int = 100) -> Drop {
        Drop(kind: .outage, culprit: culprit, start: at(start))
    }

    private func shown(_ changes: [(Int, Culprit)], at seconds: [Int]) -> [Culprit] {
        var steady = SteadyDrop(drop(changes[0].1))
        var pending = changes.dropFirst()
        var result: [Culprit] = []
        for second in changes[0].0...seconds.max()! {
            while let next = pending.first, next.0 == second {
                steady.take(drop(next.1), at: at(second))
                pending = pending.dropFirst()
            }
            if seconds.contains(second) { result.append(steady.drop(at: at(second)).culprit) }
        }
        return result
    }

    private let unknown = Culprit.undetermined(.notEnoughEvidence)

    @Test func aBetterAnswerShowsAtOnce() {
        #expect(shown([(3, unknown), (5, .wifiOrRouter), (12, .router)], at: [4, 5, 12]) == [unknown, .wifiOrRouter, .router])
    }

    @Test func anAnswerThatFlickersBackIsNeverShown() {
        let changes: [(Int, Culprit)] = [(3, .isp), (6, unknown), (7, .isp), (9, .wifiOrRouter), (11, .isp), (13, .wifi), (15, .isp)]
        #expect(shown(changes, at: Array(3...40)) == Array(repeating: .isp, count: 38))
    }

    @Test func aWorseOrDifferentAnswerShowsOnceItHasHeld() {
        #expect(shown([(5, .isp), (20, unknown)], at: [20, 27, 28]) == [.isp, .isp, unknown])
        #expect(shown([(5, .wifi), (20, .router)], at: [27, 28]) == [.wifi, .router])
        #expect(shown([(5, .wifi), (20, .router), (25, .isp)], at: [28, 32, 33]) == [.wifi, .wifi, .isp])
    }

    @Test func movingToTheHotspotShowsAtOnce() {
        var steady = SteadyDrop(drop(.router))
        var moved = drop(.router)
        moved.isOnHotspot = true
        steady.take(moved, at: at(103))
        #expect(steady.drop(at: at(103)).isOnHotspot)
        #expect(steady.drop(at: at(103)).recovery.title == "Give Zoom a moment to reconnect")
    }

    @Test func aNewDropStartsFresh() {
        var steady = SteadyDrop(drop(.isp))
        steady.take(drop(unknown, start: 400), at: at(403))
        #expect(steady.drop(at: at(403)).culprit == unknown)
    }
}

@Suite struct DropFactsTests {
    private let path = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: .init(address: "198.51.100.1", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"], answeredWhileHealthy: [])

    private struct Phase {
        var link: LinkReading
        var internet: Double?
        var router: Double? = 4
        var seconds: Int
    }

    private let strong = LinkReading.wifi(WiFiReading(signalDBm: -52, noiseDBm: -92, linkRateMbps: 800))
    private let noisy = LinkReading.wifi(WiFiReading(signalDBm: -52, noiseDBm: -70, linkRateMbps: 100))
    private let faint = LinkReading.wifi(WiFiReading(signalDBm: -84, noiseDBm: -92, linkRateMbps: 30))
    private let cable = LinkReading.wired

    private func healthy(_ link: LinkReading, seconds: Int = 40) -> Phase { Phase(link: link, internet: 20, seconds: seconds) }
    private func dead(_ link: LinkReading, router: Double? = nil, seconds: Int = 20) -> Phase { Phase(link: link, internet: nil, router: router, seconds: seconds) }
    private func gone(seconds: Int = 20) -> Phase { dead(.disconnected, seconds: seconds) }

    private func call(_ phases: [Phase]) -> CallRecord {
        var watch = CallWatch(app: "us.zoom.xos", start: callStart, path: path)
        var notes = CallNotes(timeZone: "UTC")
        var second = 0
        for phase in phases {
            for _ in 0..<phase.seconds {
                let lost = phase.link == .disconnected
                let reply = Reply(milliseconds: lost ? nil : phase.router)
                let beat = Beat(
                    time: at(second),
                    link: phase.link,
                    route: .direct,
                    router: reply,
                    homeBox: .notProbed,
                    ispEdge: Reply(milliseconds: lost || phase.internet == nil ? nil : 11),
                    internet: [Reply(milliseconds: phase.internet), Reply(milliseconds: phase.internet)]
                )
                watch.add(beat)
                notes.add(beat)
                second += 1
            }
        }
        return notes.annotate(watch.record)
    }

    private func drops(_ phases: [Phase]) -> [Drop] {
        let record = call(phases)
        return record.incidents.map { Drop($0, onCall: record.medium) }
    }

    @Test func aFadingSignalIsSaidToBeWeakAndNoiseIsNot() {
        let faded = drops([healthy(strong), dead(faint, router: 4)])
        #expect(faded.map(\.culprit) == [.isp] || faded.map(\.signalWasWeak) == [true])
        let walkedOut = drops([healthy(strong), dead(faint), gone()])
        #expect(walkedOut.map(\.culprit) == [.wifi])
        #expect(walkedOut.map(\.signalWasWeak) == [true])
        let interference = drops([healthy(strong), dead(noisy, seconds: 8)])
        #expect(interference.map(\.culprit) == [.wifi])
        #expect(interference.map(\.signalWasWeak) == [false])
    }

    @Test func eachDropHasTheConnectionItWasJudgedOn() {
        #expect(drops([healthy(cable), healthy(strong), dead(strong), healthy(strong)]).map(\.link) == [.wifi])
        #expect(drops([healthy(strong), healthy(cable), dead(cable)]).map(\.link) == [.wired])
        #expect(drops([healthy(cable), gone()]).map(\.link) == [.wired])
        #expect(drops([healthy(strong), dead(strong), dead(cable), healthy(cable)]).map(\.link) == [.wifi])
    }

    @Test(arguments: [(0, true), (2, true), (4, true), (5, false), (9, false)])
    func aConnectionLostBeforeTheDropWasNamedIsLost(secondsFirst: Int, lost: Bool) {
        let found = drops([healthy(strong), dead(strong, seconds: secondsFirst), gone()])
        #expect(found.map(\.linkLost) == [lost])
    }
}
