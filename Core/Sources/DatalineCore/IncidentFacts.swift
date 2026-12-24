import Foundation

extension Culprit {
    var canFollowALostConnection: Bool {
        switch self {
        case .wifi, .wifiOrRouter, .router: true
        case .modemOrLine, .isp, .undetermined: false
        }
    }
}

extension Incident {
    private static let weakSignalDBm = -75.0
    private static let fallenSignalDB = 15.0

    private var spell: [Beat] {
        beats.filter { beat in beat.time >= start && end.map { beat.time <= $0 } ?? true }
    }

    private var healthyLead: [Beat] {
        beats.filter { $0.time < start && $0.link != .disconnected && !$0.internetSilent }
    }

    var linkLost: Bool? {
        let spell = spell
        guard !spell.isEmpty else { return nil }
        switch kind {
        case .outage:
            guard let cut = spell.firstIndex(where: { $0.link == .disconnected }) else { return false }
            return cut < Evidence.fewestBadReplies && culprit.canFollowALostConnection
        case .degraded:
            let usual = Usual(healthyLead, orDelaysFrom: [])
            let dropped = spell.count { $0.link == .disconnected }
            let wholeBad = spell.count { $0.link != .disconnected && usual.internetBad(in: $0).allSatisfy(\.self) }
            return dropped > wholeBad && culprit.canFollowALostConnection
        }
    }

    var medium: Medium? {
        let judged = switch kind {
        case .outage: start.addingTimeInterval(Double(Evidence.fewestBadReplies))
        case .degraded: end.map { $0.addingTimeInterval(1) } ?? .distantFuture
        }
        switch beats.last(where: { $0.time < judged && $0.link != .disconnected })?.link {
        case .wifi: return .wifi
        case .wired: return .wired
        case .disconnected, nil: return nil
        }
    }

    var signalWasWeak: Bool? {
        let lead = healthyLead
        let usual = Usual(lead, orDelaysFrom: [])
        var readings = spell.filter { usual.internetBad(in: $0).contains(true) }.compactMap(\.link.reading)
        if readings.isEmpty {
            let cut = spell.first { $0.link == .disconnected }?.time ?? start
            readings = beats.filter { $0.time < cut }.compactMap(\.link.reading).suffix(CallWatch.silentBeatsToOpen)
        }
        guard let during = readings.map({ Double($0.signalDBm) }).quantile(0.5) else { return nil }
        if during < Self.weakSignalDBm { return true }
        guard let before = lead.compactMap(\.link.reading).map({ Double($0.signalDBm) }).quantile(0.5) else { return false }
        return before - during >= Self.fallenSignalDB
    }
}
