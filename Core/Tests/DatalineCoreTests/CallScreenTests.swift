import Foundation
import Testing
@testable import DatalineCore

private let routerBroken = [ChainLink(.device, .ok), ChainLink(.router, .broken), ChainLink(.internet, .unchecked)]
private let pastRouterBroken = [ChainLink(.device, .ok), ChainLink(.router, .ok), ChainLink(.internet, .broken)]
private let somewhereBroken = [ChainLink(.device, .ok), ChainLink(.internet, .broken)]

struct Wording: Sendable, CustomTestStringConvertible {
    var culprit: Culprit
    var outage: String
    var degraded: String
    var firstStep: String?
    var chain: [ChainLink]
    var after: String

    var testDescription: String { "\(culprit)" }
}

private let wordings = [
    Wording(
        culprit: .wifi,
        outage: "Your Wi‑Fi signal got too weak.",
        degraded: "Your Wi‑Fi signal is too weak for video here.",
        firstStep: "Move closer to your router.",
        chain: routerBroken,
        after: "Your Wi‑Fi signal was too weak."
    ),
    Wording(
        culprit: .wifiOrRouter,
        outage: "Your Mac lost its Wi‑Fi although the signal was strong. Your router may have restarted, or the Wi‑Fi itself failed.",
        degraded: "Your Mac keeps losing its Wi‑Fi although the signal is strong. It may be your router, or the Wi‑Fi itself.",
        chain: routerBroken,
        after: "Your Mac lost its Wi‑Fi although the signal was strong, so it was your router or the Wi‑Fi itself."
    ),
    Wording(
        culprit: .router,
        outage: "Your router stopped answering.",
        degraded: "Your router is answering too slowly.",
        chain: routerBroken,
        after: "The trouble was at your router."
    ),
    Wording(
        culprit: .modemOrLine(homeBoxAnswered: true),
        outage: "Your router works, but the internet past it doesn't.",
        degraded: "Your router works, but the internet past it is too slow.",
        chain: pastRouterBroken,
        after: "It wasn't your Wi‑Fi or router."
    ),
    Wording(
        culprit: .modemOrLine(homeBoxAnswered: false),
        outage: "Your router works, but the internet past it doesn't.",
        degraded: "Your router works, but the internet past it is too slow.",
        chain: pastRouterBroken,
        after: "It wasn't your Wi‑Fi or router."
    ),
    Wording(
        culprit: .modemOrLine(homeBoxAnswered: nil),
        outage: "Your router works, but the internet past it doesn't.",
        degraded: "Your router works, but the internet past it is too slow.",
        chain: pastRouterBroken,
        after: "It wasn't your Wi‑Fi. It was past that, at the modem, the line or your internet provider."
    ),
    Wording(
        culprit: .isp,
        outage: "Your router works, but the internet past it doesn't.",
        degraded: "Your router works, but the internet past it is too slow.",
        chain: pastRouterBroken,
        after: "It wasn't your Wi‑Fi or router."
    ),
    Wording(
        culprit: .undetermined(.noHealthyBaseline),
        outage: "The internet was already down when the call started, so dataline can't tell where it stops.",
        degraded: "The internet was already down when the call started, so dataline can't tell where it stops.",
        chain: somewhereBroken,
        after: "The internet was already down when the call started, so dataline couldn't tell where it stopped."
    ),
    Wording(
        culprit: .undetermined(.routerNeverAnswered),
        outage: "Your router never answers dataline's checks, so dataline can't tell where the trouble is.",
        degraded: "Your router never answers dataline's checks, so dataline can't tell where the trouble is.",
        chain: somewhereBroken,
        after: "Your router doesn't answer dataline's checks, so dataline couldn't tell where the trouble was."
    ),
    Wording(
        culprit: .undetermined(.ispEdgeUnknown),
        outage: "Your router answers, but dataline can't tell where past it the trouble is.",
        degraded: "Your router answers, but dataline can't tell where past it the trouble is.",
        chain: pastRouterBroken,
        after: "dataline couldn't tell where past your router the trouble was."
    ),
    Wording(
        culprit: .undetermined(.vpn),
        outage: "A VPN hides the path, so dataline can't tell where the trouble is.",
        degraded: "A VPN hides the path, so dataline can't tell where the trouble is.",
        firstStep: "Turn off your VPN.",
        chain: somewhereBroken,
        after: "A VPN hid the path, so dataline couldn't tell where the trouble was."
    ),
]

private let callStart = Date(timeIntervalSince1970: 1_796_220_000)

private func at(_ second: Int) -> Date { callStart.addingTimeInterval(Double(second)) }

private func record(_ drops: [(Incident.Kind, Culprit, start: Int, end: Int?)], end: Int?) -> CallRecord {
    let path = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1"])
    var record = CallWatch(app: "us.zoom.xos", start: callStart, path: path).record
    record.end = end.map(at)
    record.incidents = drops.map {
        Incident(kind: $0.0, start: at($0.start), end: $0.end.map(at), culprit: $0.1, path: path, beats: [], traces: [])
    }
    return record
}

private let hotspot = "Turn on Personal Hotspot on your iPhone, then pick it here. If Zoom doesn't reconnect, rejoin the call."

@Suite struct CallScreenTests {
    @Test(arguments: wordings)
    func duringADrop(wording: Wording) throws {
        for (kind, explanation) in [(Incident.Kind.outage, wording.outage), (.degraded, wording.degraded)] {
            let screen = CallScreen(call: record([(kind, wording.culprit, 100, nil)], end: nil), report: .waiting)
            guard case .during(let drop) = screen else { Issue.record("expected a drop, got \(String(describing: screen))"); return }
            #expect(drop.explanation == explanation)
            #expect(drop.firstStep == wording.firstStep)
            #expect(drop.hotspotStep == (wording.firstStep == nil ? hotspot : "Still stuck? \(hotspot)"))
            #expect(drop.chain == wording.chain)
            #expect(drop.headline(at: at(140)) == (kind == .outage ? "Your internet dropped 40 seconds ago" : "Your internet got too slow for video 40 seconds ago"))
        }
    }

    @Test(arguments: wordings)
    func afterTheCall(wording: Wording) throws {
        let call = record([(.outage, wording.culprit, 100, 193)], end: 600)
        guard case .after(let summary, .sent) = CallScreen(call: call, report: .sent) else { Issue.record("expected a summary"); return }
        #expect(summary.headline == "Your internet dropped once")
        #expect(summary.cause == wording.after)
        #expect(summary.rows.map(\.duration) == ["1 min 33 s"])
        #expect(summary.rows.map(\.label) == ["No internet"])
    }

    @Test func severalDropsAreCountedAndListed() {
        let call = record([(.outage, .isp, 100, 193), (.degraded, .modemOrLine(homeBoxAnswered: true), 300, 405)], end: 600)
        guard case .after(let summary, _) = CallScreen(call: call, report: .waiting) else { Issue.record("expected a summary"); return }
        #expect(summary.headline == "Your internet had trouble twice")
        #expect(summary.cause == "It wasn't your Wi‑Fi or router.")
        #expect(summary.rows.map(\.label) == ["No internet", "Too slow for video"])
        let mixed = record([(.outage, .isp, 100, 193), (.outage, .wifi, 300, 301), (.outage, .router, 400, nil)], end: 7600)
        guard case .after(let other, _) = CallScreen(call: mixed, report: .waiting) else { Issue.record("expected a summary"); return }
        #expect(other.headline == "Your internet dropped 3 times")
        #expect(other.cause == "It didn't have the same cause every time.")
        #expect(other.rows.map(\.duration) == ["1 min 33 s", "1 s", "2 h"])
        let slow = record([(.degraded, .isp, 100, 160), (.degraded, .isp, 300, 3900)], end: 4000)
        guard case .after(let degraded, _) = CallScreen(call: slow, report: .sent) else { Issue.record("expected a summary"); return }
        #expect(degraded.headline == "Your internet got too slow for video twice")
        #expect(degraded.rows.map(\.duration) == ["1 min", "1 h"])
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
}
