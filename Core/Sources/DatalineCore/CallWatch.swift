import Foundation

public struct CallWatch: Sendable {
    static let silentBeatsToOpen = 3
    static let goodBeatsToClose = 5
    static let poorBeatsToOpen = 5
    static let windowBeats = 60
    static let fewestBeatsToGrade = Int(100 / CallGrade.poorLossPercent) + 1
    static let leadInSeconds = 30.0
    static let historySeconds = Double(windowBeats) + leadInSeconds
    static let gapSeconds = 5.0
    static let wakingSeconds = 30.0
    static let healthyBeats = 900

    private enum Open: Sendable {
        case outage(Outage)
        case degraded(Degradation)
    }

    private struct Target: Hashable, Sendable {
        var leg: Leg
        var index: Int
    }

    public let app: String
    public let start: Date
    public private(set) var end: Date?
    public private(set) var path: PathMap
    public private(set) var incidents: [Incident] = []
    public var provider: Provider?

    private var open: Open?
    private var wokeAt: Date?
    private var history: [Beat] = []
    private var healthy: [Beat] = []
    private var usual: Usual?
    private var beatsSinceUsual = 0
    private var window: [Beat] = []
    private var suspects: [Date] = []
    private var silentStreak: [Beat] = []
    private var poorStreak = 0
    private var onCable = false
    private var internetHasAnswered = false
    private var incidentBeganBeforeAnyAnswer = false
    private var quickestInternetMs = Double.infinity
    private var samples: [Target: [Double?]] = [:]

    public init(app: String, start: Date, path: PathMap) {
        self.app = app
        self.start = start
        self.path = path
    }

    public var hasOpenIncident: Bool { open != nil }

    public var record: CallRecord {
        CallRecord(app: app, start: start, end: end, path: path, provider: provider, incidents: incidents, stats: stats)
    }

    public mutating func add(_ beat: Beat) {
        guard end == nil else { return }
        if let previous = history.last, beat.time.timeIntervalSince(previous.time) > Self.gapSeconds {
            interrupt(after: previous.time)
            wokeAt = beat.time
        }
        count(beat)
        history.append(beat)
        while let oldest = history.first, beat.time.timeIntervalSince(oldest.time) > Self.historySeconds { history.removeFirst() }
        if open != nil { incidents[incidents.count - 1].beats.append(beat) }

        if case .outage(let outage) = open {
            continueOutage(outage, with: beat)
            return
        }
        silentStreak = beat.internetSilent ? silentStreak + [beat] : []
        if let wokeAt, beat.internetSilent, beat.time.timeIntervalSince(wokeAt) < Self.wakingSeconds { return }
        wokeAt = nil
        if silentStreak.count >= Self.silentBeatsToOpen {
            openOutage()
        } else {
            grade(beat)
        }
    }

    public mutating func add(_ trace: Trace) {
        guard open != nil else { return }
        incidents[incidents.count - 1].traces.append(trace)
    }

    public mutating func use(_ newPath: PathMap) {
        var updated = newPath
        if newPath.router == path.router {
            updated.answeredWhileHealthy.formUnion(path.answeredWhileHealthy.filter { leg in
                leg == .internet || newPath.address(of: leg, target: 0) == path.address(of: leg, target: 0)
            })
        } else {
            healthy = []
            usual = nil
            forgetWindow()
        }
        path = updated
    }

    public mutating func end(at time: Date) {
        guard end == nil else { return }
        interrupt(after: time)
        end = time
    }

    private mutating func count(_ beat: Beat) {
        for leg in Leg.allCases {
            for (index, reply) in beat.replies(of: leg).enumerated() where reply != .notProbed {
                samples[Target(leg: leg, index: index), default: []].append(reply.milliseconds)
            }
        }
        if !beat.internetSilent { internetHasAnswered = true }
        if case .outage = open { return }
        guard !beat.internetSilent else { return }
        quickestInternetMs = min(quickestInternetMs, beat.slowestInternetMs)
        onCable = beat.link == .wired
        for leg in Leg.allCases where beat.replies(of: leg).contains(where: { $0.milliseconds != nil }) {
            path.answeredWhileHealthy.insert(leg)
        }
    }

    private var stats: [LegStats] {
        Leg.allCases.flatMap { leg in
            samples.keys.filter { $0.leg == leg }.sorted { $0.index < $1.index }.map { target in
                let values = samples[target] ?? []
                return LegStats(
                    leg: leg,
                    address: path.address(of: leg, target: target.index),
                    probed: values.count,
                    answered: values.compactMap(\.self).count,
                    latency: LatencyStats(samples: values)
                )
            }
        }
    }

    private mutating func learn(_ beats: [Beat]) {
        healthy += beats.filter { !$0.internetSilent && $0.link != .disconnected }
        if healthy.count >= 2 * Self.healthyBeats { healthy.removeFirst(healthy.count - Self.healthyBeats) }
    }

    private mutating func forgetWindow() {
        window = []
        suspects = []
        poorStreak = 0
    }

    private mutating func interrupt(after last: Date) {
        switch open {
        case .outage(let outage): close(at: outage.recoveringSince ?? last)
        case .degraded(let degradation): close(at: degradation.end)
        case nil: learn(window)
        }
        history = []
        forgetWindow()
        silentStreak = []
    }

    private mutating func close(at time: Date) {
        incidents[incidents.count - 1].end = time
        open = nil
        forgetWindow()
        silentStreak = []
    }

    private mutating func openIncident(_ kind: Incident.Kind, start: Date, culprit: Culprit) {
        incidentBeganBeforeAnyAnswer = !internetHasAnswered
        incidents.append(Incident(
            kind: kind,
            start: start,
            end: nil,
            culprit: named(culprit),
            path: path,
            beats: history.filter { start.timeIntervalSince($0.time) <= Self.leadInSeconds },
            traces: []
        ))
    }

    private func named(_ culprit: Culprit) -> Culprit {
        culprit == .undetermined(.notEnoughEvidence) && incidentBeganBeforeAnyAnswer ? .undetermined(.noHealthyBaseline) : culprit
    }

    private mutating func openOutage() {
        let began = silentStreak[0].time
        let lead = history.filter { $0.time < began }
        let interrupted = open != nil
        if case .degraded(let degradation) = open {
            retire(degradation, before: began)
        } else {
            learn(window.filter { $0.time < began })
        }
        var outage = Outage(usual: Usual(healthy, orDelaysFrom: window), before: lead, duringTrouble: interrupted, onCable: onCable)
        for beat in silentStreak { outage.add(beat) }
        openIncident(.outage, start: began, culprit: outage.culprit)
        open = .outage(outage)
        silentStreak = []
        forgetWindow()
    }

    private mutating func retire(_ degradation: Degradation, before outage: Date) {
        if let end = degradation.end(before: outage) {
            incidents[incidents.count - 1].end = end
        } else {
            incidents.removeLast()
        }
        open = nil
    }

    private mutating func continueOutage(_ outage: Outage, with beat: Beat) {
        var outage = outage
        if beat.internetSilent {
            outage.relapse()
            if incidents[incidents.count - 1].path.router == path.router { outage.add(beat) }
            incidents[incidents.count - 1].culprit = named(outage.culprit)
        } else {
            outage.recover(with: beat, onSameNetwork: incidents[incidents.count - 1].path.router == path.router)
        }
        if let since = outage.recoveringSince, outage.recoveredBeats >= Self.goodBeatsToClose {
            close(at: since)
        } else {
            open = .outage(outage)
        }
    }

    private mutating func grade(_ beat: Beat) {
        window.append(beat)
        beatsSinceUsual += 1
        if beat.slowestInternetMs > min(quickestInternetMs + CallGrade.poorJitterMs, CallGrade.poorLatencyMs) { suspects.append(beat.time) }
        if window.count > Self.windowBeats {
            let oldest = window.removeFirst()
            if suspects.first == oldest.time { suspects.removeFirst() }
            if open == nil { learn([oldest]) }
        }
        if case .degraded(let degradation) = open {
            continueDegradation(degradation, with: beat)
            return
        }
        guard window.count >= Self.fewestBeatsToGrade, suspects.count >= Evidence.fewestBadReplies, Self.internetIsPoor(window) else {
            poorStreak = 0
            return
        }
        if usual == nil || beatsSinceUsual >= (healthy.count < Evidence.fewestUsualReplies ? Self.poorBeatsToOpen : Self.windowBeats) {
            usual = Usual(healthy, orDelaysFrom: window)
            beatsSinceUsual = 0
        }
        guard let usual, let problems = Problems(window.map { GradedBeat($0, usual: usual) }), problems.areWorse(than: usual) else {
            poorStreak = 0
            return
        }
        poorStreak += 1
        guard poorStreak >= Self.poorBeatsToOpen, !beat.internetSilent else { return }

        learn(window.filter { $0.time < problems.first })
        var degradation = Degradation(usual: Usual(healthy, orDelaysFrom: window), before: history.filter { $0.time < problems.first }, end: problems.last, onCable: onCable)
        for beat in window where beat.time >= problems.first { degradation.add(beat) }
        degradation.judge()
        openIncident(.degraded, start: problems.first, culprit: degradation.culprit)
        open = .degraded(degradation)
    }

    private mutating func continueDegradation(_ degradation: Degradation, with beat: Beat) {
        var degradation = degradation
        if incidents[incidents.count - 1].path.router == path.router { degradation.addAndJudge(beat) }
        incidents[incidents.count - 1].culprit = named(degradation.culprit)
        if let last = degradation.lastProblem {
            degradation.end = max(last, degradation.end)
            degradation.quietBeats = 0
        } else {
            degradation.quietBeats += 1
        }
        if degradation.quietBeats >= Self.goodBeatsToClose {
            close(at: degradation.end)
        } else {
            open = .degraded(degradation)
        }
    }

    static func internetIsPoor(_ beats: [Beat]) -> Bool {
        let targets = beats.map(\.internet.count).max() ?? 0
        return targets > 0 && (0..<targets).allSatisfy { target in
            let column = beats.compactMap { beat in
                beat.internet.indices.contains(target) && beat.internet[target] != .notProbed ? Optional.some(beat.internet[target].milliseconds) : nil
            }
            return column.isEmpty || LatencyStats(samples: column).map { CallGrade($0) == .poor } ?? true
        }
    }
}
