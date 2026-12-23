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

    private enum Open: Sendable {
        case outage(silent: [Beat], recovering: Recovery?)
        case degraded(lastProblem: Date, quietBeats: Int, mostProblems: Int)
    }

    private struct Recovery: Sendable {
        var since: Date
        var beats: Int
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
    private var history: [Beat] = []
    private var window: [Beat] = []
    private var silentStreak: [Beat] = []
    private var poorStreak = 0
    private var onCable = false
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
        }
        count(beat)
        history.append(beat)
        history.removeAll { beat.time.timeIntervalSince($0.time) > Self.historySeconds }
        if open != nil { incidents[incidents.count - 1].beats.append(beat) }

        if case .outage(let silent, let recovering) = open {
            continueOutage(beat, silent: silent, recovering: recovering)
            return
        }
        silentStreak = beat.internetSilent ? silentStreak + [beat] : []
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
            window = []
            poorStreak = 0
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

    private mutating func interrupt(after last: Date) {
        switch open {
        case .outage(_, let recovering): close(at: recovering?.since ?? last)
        case .degraded(let lastProblem, _, _): close(at: lastProblem)
        case nil: break
        }
        history = []
        window = []
        silentStreak = []
        poorStreak = 0
    }

    private mutating func close(at time: Date) {
        incidents[incidents.count - 1].end = time
        open = nil
        window = []
        silentStreak = []
        poorStreak = 0
    }

    private mutating func openIncident(_ kind: Incident.Kind, start: Date) {
        incidents.append(Incident(
            kind: kind,
            start: start,
            end: nil,
            culprit: .undetermined(.noHealthyBaseline),
            path: path,
            beats: history.filter { start.timeIntervalSince($0.time) <= Self.leadInSeconds },
            traces: []
        ))
    }

    private mutating func openOutage() {
        let silent = silentStreak
        let began = silent[0].time
        if case .degraded = open { retireDegraded(before: began) }
        openIncident(.outage, start: began)
        open = .outage(silent: silent, recovering: nil)
        judgeOutage(silent)
        silentStreak = []
        window = []
        poorStreak = 0
    }

    private mutating func retireDegraded(before outage: Date) {
        if incidents[incidents.count - 1].start >= outage {
            incidents.removeLast()
        } else {
            let earlier = problems(in: window).last { $0 < outage }
            incidents[incidents.count - 1].end = earlier ?? incidents[incidents.count - 1].start
        }
        open = nil
    }

    private mutating func continueOutage(_ beat: Beat, silent: [Beat], recovering: Recovery?) {
        if beat.internetSilent {
            let all = silent + [beat]
            open = .outage(silent: all, recovering: nil)
            if incidents[incidents.count - 1].path.router == path.router { judgeOutage(all) }
            return
        }
        let recovery = Recovery(since: recovering?.since ?? beat.time, beats: (recovering?.beats ?? 0) + 1)
        if recovery.beats >= Self.goodBeatsToClose {
            close(at: recovery.since)
        } else {
            open = .outage(silent: silent, recovering: recovery)
        }
    }

    private mutating func judgeOutage(_ silent: [Beat]) {
        let index = incidents.count - 1
        let incident = incidents[index]
        incidents[index].culprit = Culprit.outage(silent, incident: incident.beats, path: incident.path, onCable: onCable)
    }

    private mutating func judgeDegraded(opening: Bool) {
        let index = incidents.count - 1
        let incident = incidents[index]
        if let culprit = Culprit.degraded(window, path: incident.path, onCable: onCable) {
            incidents[index].culprit = culprit
        } else if opening, let drop = window.first(where: { $0.link == .disconnected }) {
            incidents[index].culprit = Culprit.lostLink(at: drop.time, in: incident.beats, onCable: onCable)
        }
    }

    static func isPoor(_ column: [Double?]) -> Bool {
        LatencyStats(samples: column).map { CallGrade($0) == .poor } ?? true
    }

    static func internetIsPoor(_ beats: [Beat]) -> Bool {
        let internet = beats.columns(of: .internet)
        return !internet.isEmpty && internet.allSatisfy(isPoor)
    }

    private mutating func grade(_ beat: Beat) {
        window.append(beat)
        if window.count > Self.windowBeats { window.removeFirst() }
        let poor = window.count >= Self.fewestBeatsToGrade && Self.internetIsPoor(window)
        poorStreak = poor ? poorStreak + 1 : 0

        switch open {
        case .degraded(let lastProblem, let quietBeats, let mostProblems):
            if poor {
                let found = problems(in: window)
                if found.count >= mostProblems, incidents[incidents.count - 1].path.router == path.router {
                    judgeDegraded(opening: false)
                }
                let latest = found.last.map { max($0, lastProblem) } ?? lastProblem
                open = .degraded(lastProblem: latest, quietBeats: 0, mostProblems: max(found.count, mostProblems))
            } else if quietBeats + 1 >= Self.goodBeatsToClose {
                close(at: lastProblem)
            } else {
                open = .degraded(lastProblem: lastProblem, quietBeats: quietBeats + 1, mostProblems: mostProblems)
            }
        case nil where poorStreak >= Self.poorBeatsToOpen && !beat.internetSilent:
            let found = problems(in: window)
            openIncident(.degraded, start: found.first ?? beat.time)
            open = .degraded(lastProblem: found.last ?? beat.time, quietBeats: 0, mostProblems: found.count)
            judgeDegraded(opening: true)
        default:
            break
        }
    }

    private func problems(in beats: [Beat]) -> [Date] {
        var previous: [Int: Double] = [:]
        var times: [Date] = []
        for beat in beats {
            var allBad = true
            for (index, reply) in beat.internet.enumerated() {
                guard let ms = reply.milliseconds else { continue }
                let jumped = previous[index].map { abs(ms - $0) > CallGrade.poorJitterMs } ?? false
                if ms <= CallGrade.poorLatencyMs && !jumped { allBad = false }
                previous[index] = ms
            }
            if allBad { times.append(beat.time) }
        }
        return times
    }
}
