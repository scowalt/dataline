import Foundation

public enum CallSample: String, CaseIterable, Sendable {
    case consent
    case consentRefused
    case before
    case wifi
    case wifiOrRouter
    case router
    case modemAnswered
    case modemSilent
    case modemUnknown
    case isp
    case slow
    case noBaseline
    case routerSilent
    case ispEdgeUnknown
    case vpn
    case sent
    case waiting
    case paused
    case refused

    public var state: SharingState {
        switch self {
        case .consent, .consentRefused: .notLinked
        case .paused: .paused(sharingWith: "Sam")
        case .refused: .refused(sharingWith: "Sam")
        default: .on(sharingWith: "Sam")
        }
    }

    private var culprit: Culprit? {
        switch self {
        case .wifi: .wifi
        case .wifiOrRouter: .wifiOrRouter
        case .router: .router
        case .modemAnswered: .modemOrLine(homeBoxAnswered: true)
        case .modemSilent: .modemOrLine(homeBoxAnswered: false)
        case .modemUnknown: .modemOrLine(homeBoxAnswered: nil)
        case .isp, .slow: .isp
        case .noBaseline: .undetermined(.noHealthyBaseline)
        case .routerSilent: .undetermined(.routerNeverAnswered)
        case .ispEdgeUnknown: .undetermined(.ispEdgeUnknown)
        case .vpn: .undetermined(.vpn)
        case .consent, .consentRefused, .before, .sent, .waiting, .paused, .refused: nil
        }
    }

    public var live: CallRecord? {
        guard let culprit else { return nil }
        let now = Date()
        return record(start: now.addingTimeInterval(-600), end: nil, drops: [(self == .slow ? .degraded : .outage, culprit, now.addingTimeInterval(-40), nil)])
    }

    public var finished: CallRecord? {
        guard self == .sent || self == .waiting else { return nil }
        let start = Date(timeIntervalSince1970: 1_798_570_800)
        return record(start: start, end: start.addingTimeInterval(2820), drops: [
            (.outage, .isp, start.addingTimeInterval(848), start.addingTimeInterval(941)),
            (.degraded, .modemOrLine(homeBoxAnswered: true), start.addingTimeInterval(1860), start.addingTimeInterval(1965)),
        ])
    }

    private func record(start: Date, end: Date?, drops: [(Incident.Kind, Culprit, Date, Date?)]) -> CallRecord {
        let path = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1"])
        var record = CallWatch(app: "us.zoom.xos", start: start, path: path).record
        record.end = end
        record.incidents = drops.map { Incident(kind: $0.0, start: $0.2, end: $0.3, culprit: $0.1, path: path, beats: [], traces: []) }
        return record
    }
}
