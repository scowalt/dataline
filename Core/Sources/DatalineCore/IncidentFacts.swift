import Foundation

extension Culprit {
    var canFollowALostConnection: Bool {
        switch self {
        case .wifi, .wifiOrRouter, .router: true
        case .modemOrLine, .isp: false
        case .undetermined(let reason): reason == .phoneHotspot
        }
    }
}

extension Incident {
    private static let weakSignalDBm = -75.0
    private static let fallenSignalDB = 15.0

    private var spell: [Beat] {
        beats.filter { beat in beat.time >= start && end.map { beat.time <= $0 } ?? true }
    }

    private var gradedSpell: [GradedBeat] {
        var grader = SecondGrader()
        let graded = beats.map { grader.grade($0) }
        return graded.filter { graded in graded.beat.time >= start && end.map { graded.beat.time <= $0 } ?? true }
    }

    private var healthyLead: [Beat] {
        beats.filter { $0.time < start && $0.link.isJoined && !$0.internetSilent }
    }

    var linkLost: Bool? {
        let spell = spell
        guard !spell.isEmpty else { return nil }
        switch kind {
        case .outage:
            guard let cut = spell.firstIndex(where: { !$0.link.isJoined }) else { return false }
            return cut < Evidence.fewestBadReplies && culprit.canFollowALostConnection
        case .degraded:
            let dropped = spell.count { !$0.link.isJoined }
            let wholeBad = gradedSpell.count { $0.beat.link.isJoined && $0.isWhollyBad }
            return dropped > wholeBad && culprit.canFollowALostConnection
        }
    }

    var medium: Medium? {
        let judged = switch kind {
        case .outage: start.addingTimeInterval(Double(Evidence.fewestBadReplies))
        case .degraded: end.map { $0.addingTimeInterval(1) } ?? .distantFuture
        }
        let lost = spell.first { !$0.link.isJoined && $0.time < judged }?.time
        switch beats.last(where: { $0.time < lost ?? judged && $0.link.isJoined })?.link {
        case .wifi: return .wifi
        case .wired: return .wired
        case .disconnected, .off, nil: return nil
        }
    }

    var signalWasWeak: Bool? {
        let lead = healthyLead
        var readings = gradedSpell.filter(\.isBad).compactMap(\.beat.link.reading)
        if readings.isEmpty {
            let cut = spell.first { !$0.link.isJoined }?.time ?? start
            readings = beats.filter { $0.time < cut }.compactMap(\.link.reading).suffix(CallWatch.silentBeatsToOpen)
        }
        guard let during = readings.map({ Double($0.signalDBm) }).quantile(0.5) else { return nil }
        if during < Self.weakSignalDBm { return true }
        guard let before = lead.compactMap(\.link.reading).map({ Double($0.signalDBm) }).quantile(0.5) else { return false }
        return before - during >= Self.fallenSignalDB
    }
}
