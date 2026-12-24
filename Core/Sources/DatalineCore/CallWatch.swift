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
    static let healthyBeats = 600
    static let switchingSeconds = 15.0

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
    private var grader = SecondGrader()
    private var healthy: [GradedBeat] = []
    private var window: [GradedBeat] = []
    private var badSeconds: [Date] = []
    private var silentStreak: [Beat] = []
    private var pathBeforeSilence: PathMap?
    private var poorStreak = 0
    private var onCable = false
    private var linkIsUnknown = false
    private var internetHasAnswered = false
    private var incidentBeganBeforeAnyAnswer = false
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
        if linkIsUnknown, beat.link.isJoined {
            onCable = beat.link == .wired
            linkIsUnknown = false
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
        if silentStreak.count == 1 { pathBeforeSilence = path }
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
        let leavesTheHotspot = path.isPhoneHotspot && !newPath.isPhoneHotspot && newPath.router != path.router
        if leavesTheHotspot || newPath.isPhoneHotspot && !path.isPhoneHotspot { forgetTheSwitch() }
        if leavesTheHotspot { leaveTheHotspot() }
        var updated = newPath
        if newPath.router == path.router {
            updated.answeredWhileHealthy.formUnion(path.answeredWhileHealthy.filter { leg in
                leg == .internet || newPath.address(of: leg, target: 0) == path.address(of: leg, target: 0)
            })
        } else {
            if case .outage(var outage) = open {
                outage.moveToAnotherNetwork()
                open = .outage(outage)
            }
            if case .degraded(let degradation) = open, newPath.isPhoneHotspot != path.isPhoneHotspot {
                close(at: degradation.end)
            }
            healthy = []
            grader = SecondGrader()
            forgetWindow()
        }
        path = updated
    }

    private mutating func forgetTheSwitch() {
        var silence = silentStreak
        if case .outage = open, let incident = incidents.last, incident.path.isPhoneHotspot == path.isPhoneHotspot {
            silence = incident.beats.filter { $0.time >= incident.start }
        }
        guard let began = silence.first?.time, let left = silence.firstIndex(where: { !$0.link.isJoined }), left < Self.silentBeatsToOpen,
              let now = history.last?.time, now.timeIntervalSince(began) <= Self.switchingSeconds else { return }
        if case .outage = open {
            incidents.removeLast()
            open = nil
        }
        silentStreak = []
    }

    private mutating func leaveTheHotspot() {
        if case .outage(let outage) = open, incidents.last?.path.isPhoneHotspot == true {
            close(at: outage.recoveringSince ?? history.last?.time ?? start)
        }
        history = []
        silentStreak = []
        linkIsUnknown = true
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

    private mutating func learn(_ beats: [GradedBeat]) {
        healthy += beats.filter { !$0.beat.internetSilent && $0.beat.link.isJoined }
        if healthy.count >= Self.healthyBeats + Self.windowBeats { healthy.removeFirst(healthy.count - Self.healthyBeats) }
    }

    private var usual: Usual { Usual(healthy.map(\.beat), orDelaysFrom: window.map(\.beat)) }

    private mutating func forgetWindow() {
        window = []
        badSeconds = []
        poorStreak = 0
    }

    private mutating func interrupt(after last: Date) {
        switch open {
        case .outage(let outage): close(at: outage.recoveringSince ?? last)
        case .degraded(let degradation): close(at: degradation.end)
        case nil: learn(window)
        }
        history = []
        grader = SecondGrader()
        forgetWindow()
        silentStreak = []
    }

    private mutating func close(at time: Date) {
        incidents[incidents.count - 1].end = time
        open = nil
        forgetWindow()
        silentStreak = []
    }

    private mutating func openIncident(_ kind: Incident.Kind, start: Date, culprit: Culprit, on network: PathMap) {
        incidentBeganBeforeAnyAnswer = !internetHasAnswered
        incidents.append(Incident(
            kind: kind,
            start: start,
            end: nil,
            culprit: named(culprit, on: network),
            path: network,
            beats: history.filter { start.timeIntervalSince($0.time) <= Self.leadInSeconds },
            traces: []
        ))
    }

    private func named(_ culprit: Culprit, on network: PathMap) -> Culprit {
        if network.isPhoneHotspot { return .undetermined(.phoneHotspot) }
        return culprit == .undetermined(.notEnoughEvidence) && incidentBeganBeforeAnyAnswer ? .undetermined(.noHealthyBaseline) : culprit
    }

    private mutating func openOutage() {
        let began = silentStreak[0].time
        let lead = history.filter { $0.time < began }
        let interrupted = open != nil
        if case .degraded(let degradation) = open {
            retire(degradation, before: began)
        } else {
            learn(window.filter { $0.beat.time < began })
        }
        var outage = Outage(usual: usual, before: lead, duringTrouble: interrupted, onCable: onCable)
        for beat in silentStreak { outage.add(beat) }
        let atStart = pathBeforeSilence.map { $0.isPhoneHotspot == path.isPhoneHotspot ? path : $0 } ?? path
        openIncident(.outage, start: began, culprit: outage.culprit, on: atStart)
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
            incidents[incidents.count - 1].culprit = named(outage.culprit, on: incidents[incidents.count - 1].path)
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
        let graded = grader.grade(beat)
        window.append(graded)
        if graded.isBad { badSeconds.append(beat.time) }
        if window.count > Self.windowBeats {
            let oldest = window.removeFirst()
            if badSeconds.first == oldest.beat.time { badSeconds.removeFirst() }
            if open == nil { learn([oldest]) }
        }
        if case .degraded(let degradation) = open {
            continueDegradation(degradation, with: graded)
            return
        }
        guard window.count >= Self.fewestBeatsToGrade, badSeconds.count >= Evidence.fewestBadReplies,
              let poor = PoorSpell(window, accepting: isMoreThanUsual) else {
            poorStreak = 0
            return
        }
        poorStreak += 1
        guard poorStreak >= Self.poorBeatsToOpen, !beat.internetSilent else { return }

        learn(window.filter { $0.beat.time < poor.first })
        var degradation = Degradation(usual: usual, before: history.filter { $0.time < poor.first }, poor: poor, onCable: onCable)
        for graded in window where graded.beat.time >= poor.first { degradation.add(graded) }
        degradation.judge()
        openIncident(.degraded, start: poor.first, culprit: degradation.culprit, on: path)
        open = .degraded(degradation)
    }

    private func isMoreThanUsual(_ trouble: Usual.Trouble, _ now: BadCount) -> Bool {
        var usually = BadCount()
        for graded in healthy { for isBad in graded.bad(trouble) { usually.add(bad: isBad) } }
        return usually.total < now.total || now.isWorse(than: usually, chance: Evidence.chanceToCallInternetBad)
    }

    private mutating func continueDegradation(_ degradation: Degradation, with graded: GradedBeat) {
        var degradation = degradation
        let poor = badSeconds.count >= Evidence.fewestBadReplies ? PoorSpell(window) : nil
        if incidents[incidents.count - 1].path.router == path.router { degradation.addAndJudge(graded, poor: poor) }
        incidents[incidents.count - 1].culprit = named(degradation.culprit, on: incidents[incidents.count - 1].path)
        if let poor {
            degradation.end = max(poor.last, degradation.end)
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
}
