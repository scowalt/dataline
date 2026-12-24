import DatalineCore
import Foundation
import Testing

struct Plan {
    var length: Int
    var troubles: [Trouble] = []
    var asleep = 0..<0
    var moves: [Int: PathMap] = [:]
    var home: (Int, inout SeededGenerator) -> Home
}

struct Situation: Sendable, CustomTestStringConvertible {
    enum Answer: Sendable {
        case named(Set<String>, atLeast: Double)
        case nothing(atLeast: Double)
    }

    var name: String
    var path = Situation.plainPath
    var answer: Answer
    var plan: @Sendable (inout SeededGenerator) -> Plan

    var testDescription: String { name }

    static let plainPath = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: .init(address: "203.0.113.1", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"])
    static let modemPath = PathMap(router: "192.168.1.1", homeBox: "192.168.100.1", ispEdge: .init(address: "203.0.113.1", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"])
    static let hotspotPath = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1", "8.8.8.8"], isPhoneHotspot: true)
    static let carrierHotspotPath = PathMap(router: "172.20.10.1", homeBox: nil, ispEdge: .init(address: "198.51.100.9", ttl: 2), internet: ["1.1.1.1", "8.8.8.8"], isPhoneHotspot: true)

    static let callStart = Date(timeIntervalSince1970: 1_800_000_000)

    func call(run: Int, changing change: (Int, inout Home) -> Void = { _, _ in }, each observe: (CallWatch, Beat) -> Void) -> (watch: CallWatch, plan: Plan) {
        var random = SeededGenerator(name, run: run)
        let plan = plan(&random)
        var watch = CallWatch(app: "us.zoom.xos", start: Self.callStart, path: path)
        for second in 0..<plan.length where !plan.asleep.contains(second) {
            if let moved = plan.moves[second] { watch.use(moved) }
            var home = plan.home(second, &random)
            change(second, &home)
            let beat = home.beat(at: Self.callStart + Double(second), path: watch.path, using: &random)
            watch.add(beat)
            observe(watch, beat)
        }
        watch.end(at: Self.callStart + Double(plan.length))
        return (watch, plan)
    }

    func outcome(run: Int) -> Outcome {
        let start = Self.callStart
        var shown: [Int: Set<String>] = [:]
        var parts: [Int: [Set<Part>]] = [:]
        var firstAnswer: Date?
        var shownWhileSwitching: Set<String> = []
        var lastCount = 0
        let (watch, plan) = call(run: run) { watch, beat in
            if firstAnswer == nil, beat.internet.contains(where: { $0.milliseconds != nil }) { firstAnswer = beat.time }
            let count = watch.incidents.count
            if count < lastCount {
                shownWhileSwitching.formUnion(shown.removeValue(forKey: count) ?? [])
                parts[count] = nil
            }
            lastCount = count
            if count > 0, watch.hasOpenIncident, let culprit = watch.incidents.last?.culprit, shown[count - 1, default: []].insert(culprit.label).inserted {
                parts[count - 1, default: []].append(culprit.parts)
            }
        }

        let found = watch.incidents.enumerated().map { index, incident in
            let from = Int(incident.start.timeIntervalSince(start))
            let to = Int(incident.end!.timeIntervalSince(start))
            let atFault = plan.troubles.filter { $0.seconds.lowerBound <= to && from <= $0.seconds.upperBound }.map(\.part)
            func blamesAnother(_ parts: Set<Part>) -> Bool { !parts.isEmpty && parts.isDisjoint(with: atFault) }
            let neverGotThrough = incident.kind == .outage && firstAnswer.map { $0 >= incident.start } ?? true
            let shownLabels = shown[index, default: []].union([incident.culprit.label])
            let pathAtStart = plan.moves.filter { $0.key <= from }.max { $0.key < $1.key }?.value ?? path
            let phone = "undetermined(phoneHotspot)"
            let startedOnHotspot = pathAtStart.router?.hasPrefix("172.20.10.") == true
            let homeAgain = plan.moves.filter { $0.key >= from && !$0.value.isPhoneHotspot }.keys.min()
            return Outcome.Found(
                kind: incident.kind,
                label: incident.culprit.label,
                seconds: from..<max(to, from + 1),
                isFalseAlarm: atFault.isEmpty,
                namesAnotherPart: blamesAnother(incident.culprit.parts),
                namedAnotherPartOnTheWay: parts[index, default: []].contains(where: blamesAnother),
                misstatesWhatWorked: shownLabels.contains(neverGotThrough ? "undetermined(notEnoughEvidence)" : "undetermined(noHealthyBaseline)"),
                startedOnHotspot: startedOnHotspot,
                misstatesTheHotspot: startedOnHotspot ? shownLabels != [phone] : shownLabels.contains(phone),
                followsHerHome: startedOnHotspot && homeAgain.map { to > $0 } == true
            )
        }
        return Outcome(found: found, shownWhileSwitching: shownWhileSwitching)
    }
}

struct Outcome: Sendable {
    struct Found: Sendable {
        var kind: Incident.Kind
        var label: String
        var seconds: Range<Int>
        var isFalseAlarm: Bool
        var namesAnotherPart: Bool
        var namedAnotherPartOnTheWay: Bool
        var misstatesWhatWorked: Bool
        var startedOnHotspot: Bool
        var misstatesTheHotspot: Bool
        var followsHerHome: Bool
    }

    var found: [Found]
    var shownWhileSwitching: Set<String>

    var isWrong: Bool { found.contains(where: \.namesAnotherPart) }
    var wasWrongOnTheWay: Bool { found.contains(where: \.namedAnotherPartOnTheWay) }
    var hasFalseAlarm: Bool { found.contains(where: \.isFalseAlarm) }
    var misstatesWhatWorked: Bool { found.contains(where: \.misstatesWhatWorked) }
    var misstatesTheHotspot: Bool { found.contains(where: \.misstatesTheHotspot) }
    var followsHerHome: Bool { found.contains(where: \.followsHerHome) }

    var main: Found? { found.max { $0.seconds.count < $1.seconds.count } }
}

struct Tallied {
    var situation: Situation
    var outcomes: [Outcome]

    func share(_ matches: (Outcome) -> Bool) -> Double {
        Double(outcomes.count(where: matches)) / Double(outcomes.count)
    }

    var row: String {
        let answers = Dictionary(grouping: outcomes) { $0.main.map { "\($0.kind.rawValue) \($0.label)" } ?? "nothing" }
            .sorted { ($1.value.count, $0.key) < ($0.value.count, $1.key) }
            .map { "\($0.key) \(percent(Double($0.value.count) / Double(outcomes.count)))" }
        return "| \(situation.name) | \(percent(share(\.isWrong))) | \(percent(share(\.wasWrongOnTheWay))) | \(percent(share(\.hasFalseAlarm))) | \(answers.joined(separator: ", ")) |"
    }

    private func percent(_ share: Double) -> String {
        "\((share * 1000).rounded() / 10)%"
    }
}
