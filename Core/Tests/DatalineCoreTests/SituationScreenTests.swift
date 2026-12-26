import Foundation
import Testing
@testable import DatalineCore

private struct Shown: Hashable {
    var culprit: String
    var link: Medium?
    var linkLost: Bool?
}

private enum Variant: CaseIterable {
    case asWritten
    case onCable
    case connectionPulled
    case cablePulled
    case neverConnected

    func change(run: Int) -> (Int, inout Home) -> Void {
        var random = SeededGenerator("\(self)", run: run)
        let from = run.isMultiple(of: 2) ? random.between(0...8) : random.between(9...240)
        let gone = from..<(from + random.between(2...90))
        return { second, home in
            switch self {
            case .asWritten: break
            case .onCable, .cablePulled:
                home.wired = true
                home.wifiIsOn = true
                if self == .cablePulled, gone.contains(second) { home.joined = false }
            case .connectionPulled:
                if gone.contains(second) { home.joined = false }
            case .neverConnected:
                home.joined = false
            }
        }
    }
}

private struct Findings {
    var shown: Set<Shown> = []
    var mistakes: Set<String> = []

    mutating func check(_ drop: Drop, onHotspot: Bool, in context: String) {
        shown.insert(Shown(culprit: drop.culprit.label, link: drop.link, linkLost: drop.linkLost))
        let recovery = drop.recovery
        let blame = [drop.explanation, recovery.title, drop.cause]
        let everything = blame + [recovery.detail, drop.headline(at: drop.start + 40)]
        let namesACable = everything.contains { $0.localizedCaseInsensitiveContains("cable") || $0.localizedCaseInsensitiveContains("wired") }
        let namesWiFi = blame.contains { $0.contains("Wi‑Fi") || $0.contains("Wi-Fi") }
        let what = "\(context): \(drop.culprit.label), link \(drop.link.map(\.rawValue) ?? "none"), linkLost \(drop.linkLost.map { "\($0)" } ?? "unknown")"
        if onHotspot, everything.contains(where: { $0.localizedCaseInsensitiveContains("turn on personal hotspot") }) {
            mistakes.insert("she is told to turn on the hotspot she is using. \(what)")
        }
        let namesAHomeBox = ["router", "modem", "provider", "the line"].contains { word in everything.contains { $0.localizedCaseInsensitiveContains(word) } }
        if drop.culprit == .undetermined(.phoneHotspot), namesAHomeBox {
            mistakes.insert("a hotspot drop names a part of the home. \(what)")
        }
        switch drop.link {
        case .wifi where namesACable: mistakes.insert("a Wi-Fi drop mentions a cable. \(what)")
        case .wired where namesWiFi: mistakes.insert("a cable drop blames Wi-Fi. \(what)")
        case nil where drop.culprit == .router && (namesACable || namesWiFi): mistakes.insert("a router drop on no known link names one. \(what)")
        default: break
        }
    }

    mutating func play(_ situation: Situation, _ variant: Variant, run: Int) throws {
        let context = "\(situation.name), \(variant), run \(run)"
        var notes = CallNotes(timeZone: "UTC")
        var last = ""
        let (watch, _) = situation.call(run: run, changing: variant.change(run: run)) { watch, beat in
            notes.add(beat)
            guard watch.hasOpenIncident, let open = watch.incidents.last else { return }
            let now = "\(watch.incidents.count) \(open.culprit.label) \(beat.link.isJoined) \(open.beats.count / 10) \(watch.path.isPhoneHotspot)"
            guard now != last else { return }
            last = now
            guard case .during(let drop) = CallScreen(call: notes.annotate(watch.record), report: .waiting) else {
                mistakes.insert("\(context): an open drop shows nothing")
                return
            }
            check(drop, onHotspot: watch.path.isPhoneHotspot, in: "\(context), during")
        }
        let record = notes.annotate(watch.record)
        guard !record.incidents.isEmpty else { return }
        guard case .after(let summary, _) = CallScreen(call: record, report: .sent) else {
            mistakes.insert("\(context): a call with drops shows no summary")
            return
        }
        for drop in summary.drops { check(drop, onHotspot: false, in: "\(context), after") }

        let body = try CallReport.body(for: record, appVersion: "0.2.0")
        let report = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let sent = try #require(report["incidents"] as? [[String: Any]])
        for (incident, drop) in zip(sent, summary.drops) {
            let culprit = try #require(incident["culprit"] as? [String: Any])
            let matches = drop.culprit.label.hasPrefix(culprit["kind"] as? String ?? "?")
                && incident["linkLost"] as? Bool == drop.linkLost
                && (incident["link"] as? String ?? record.medium?.rawValue) == drop.link?.rawValue
            if !matches { mistakes.insert("\(context): the report and the screen disagree on \(drop.culprit.label)") }
        }
        if sent.count != summary.drops.count { mistakes.insert("\(context): the report has \(sent.count) drops and the screen \(summary.drops.count)") }
    }
}

@Suite struct SituationScreenTests {
    private static let runs = 4

    @Test func everyDropTheEngineProducesNamesOnlyTheConnectionItWasOn() async throws {
        let findings = try await withThrowingTaskGroup { group in
            for situation in Situation.all {
                group.addTask {
                    var findings = Findings()
                    for variant in Variant.allCases {
                        for run in 0..<Self.runs { try findings.play(situation, variant, run: run) }
                    }
                    return findings
                }
            }
            return try await group.reduce(into: Findings()) { total, one in
                total.shown.formUnion(one.shown)
                total.mistakes.formUnion(one.mistakes)
            }
        }
        #expect(findings.mistakes.sorted().prefix(12) == [], "\(findings.mistakes.count) mistakes")

        let expected: [Shown] = [
            Shown(culprit: "router", link: .wifi, linkLost: true),
            Shown(culprit: "router", link: .wifi, linkLost: false),
            Shown(culprit: "router", link: .wired, linkLost: true),
            Shown(culprit: "router", link: .wired, linkLost: false),
            Shown(culprit: "wifiOrRouter", link: .wifi, linkLost: true),
            Shown(culprit: "wifiOrRouter", link: .wifi, linkLost: false),
            Shown(culprit: "wifiOrRouter", link: nil, linkLost: true),
            Shown(culprit: "wifi", link: .wifi, linkLost: true),
            Shown(culprit: "wifi", link: .wifi, linkLost: false),
            Shown(culprit: "isp", link: .wifi, linkLost: false),
            Shown(culprit: "isp", link: .wired, linkLost: false),
            Shown(culprit: "modemOrLine(true)", link: .wifi, linkLost: false),
            Shown(culprit: "modemOrLine(true)", link: .wired, linkLost: false),
            Shown(culprit: "modemOrLine(false)", link: .wired, linkLost: false),
            Shown(culprit: "modemOrLine(nil)", link: .wired, linkLost: false),
            Shown(culprit: "undetermined(notEnoughEvidence)", link: .wired, linkLost: false),
            Shown(culprit: "undetermined(noHealthyBaseline)", link: .wired, linkLost: false),
            Shown(culprit: "undetermined(ispEdgeUnknown)", link: .wired, linkLost: false),
            Shown(culprit: "undetermined(routerNeverAnswered)", link: .wired, linkLost: false),
            Shown(culprit: "undetermined(phoneHotspot)", link: .wifi, linkLost: false),
            Shown(culprit: "undetermined(phoneHotspot)", link: .wifi, linkLost: true),
            Shown(culprit: "undetermined(phoneHotspot)", link: .wired, linkLost: false),
        ]
        #expect(expected.filter { !findings.shown.contains($0) } == [])
    }
}

@Suite struct RouterRestartScreenTests {
    private func shownInTurn(_ situation: Situation, run: Int) -> [String] {
        var steady: SteadyDrop?
        var texts: [String] = []
        var notes = CallNotes(timeZone: "UTC")
        _ = situation.call(run: run) { watch, beat in
            notes.add(beat)
            guard watch.hasOpenIncident, let open = watch.incidents.last else { return }
            let drop = Drop(open, onCall: notes.annotate(watch.record).medium)
            if steady == nil { steady = SteadyDrop(drop) } else { steady?.take(drop, at: beat.time) }
            let text = steady!.drop(at: beat.time).explanation
            if texts.last != text { texts.append(text) }
        }
        return texts
    }

    @Test(arguments: ["Router reboot of 40 to 180 s", "Router reboot, Wi-Fi gone after 1 s", "Router reboot, link held 6 s"])
    func aRestartingRouterIsNamedWithoutEverGoingBack(name: String) throws {
        let situation = try #require(Situation.all.first { $0.name == name })
        let cantTell = "dataline can't tell yet where the trouble is."
        let stillOnWiFi = "Your Mac was still on Wi‑Fi when nothing got through your router. It may be the router or the Wi‑Fi."
        let lostWiFi = "Your Mac lost its Wi‑Fi although the signal was strong. Your router may be restarting, or the Wi‑Fi itself failed."
        let restarted = "Your router seems to have restarted or lost power."
        let order = [cantTell, stillOnWiFi, lostWiFi, restarted]
        for run in 0..<8 {
            let texts = shownInTurn(situation, run: run)
            #expect(texts.last == restarted, "run \(run): \(texts)")
            #expect(texts == order.filter(texts.contains), "run \(run): \(texts)")
        }
    }
}

@Suite struct PulledCableScreenTests {
    @Test(arguments: Situation.pulledCables)
    func aPulledCableIsNeverReadAsARestartingRouter(situation: Situation) {
        var drops = 0
        for run in 0..<40 {
            var notes = CallNotes(timeZone: "UTC")
            let (watch, _) = situation.call(run: run) { watch, beat in
                notes.add(beat)
                guard watch.hasOpenIncident, case .during(let drop) = CallScreen(call: notes.annotate(watch.record), report: .waiting) else { return }
                #expect(drop.link == .wired, "run \(run)")
                #expect(!drop.explanation.contains("restarted"), "run \(run)")
            }
            guard case .after(let summary, _) = CallScreen(call: notes.annotate(watch.record), report: .sent) else { continue }
            for drop in summary.drops {
                drops += 1
                #expect(drop.link == .wired, "run \(run)")
                #expect(drop.linkLost == true, "run \(run)")
                #expect(summary.cause == "Your Mac lost its wired connection, so check the cable first.", "run \(run)")
            }
        }
        #expect(drops >= 30)
    }
}

@Suite struct GoingHomeScreenTests {
    @Test(arguments: Situation.goingHome)
    func onceTheMacIsHomeNothingBlamesThePhoneAndTheHotspotIsOfferedAgain(situation: Situation) {
        var shownAtHome = 0
        for run in 0..<40 {
            var notes = CallNotes(timeZone: "UTC")
            _ = situation.call(run: run) { watch, beat in
                notes.add(beat)
                guard !watch.path.isPhoneHotspot, watch.hasOpenIncident,
                      case .during(let drop) = CallScreen(call: notes.annotate(watch.record), report: .waiting) else { return }
                shownAtHome += 1
                let text = [drop.explanation, drop.recovery.title, drop.recovery.detail].joined(separator: " ")
                #expect(!text.contains("phone's connection") && !text.contains("Move your phone") && !text.contains("hotspot now"), "run \(run): \(text)")
                #expect(text.contains("on Personal Hotspot"), "run \(run): \(text)")
            }
        }
        #expect(shownAtHome > 0 || situation.name == "Back to a home that works")
    }
}
