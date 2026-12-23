#if os(macOS) && DEBUG
import DatalineCore
import Foundation

enum CallSample: String {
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

    var state: SharingState {
        switch self {
        case .consent, .consentRefused: .notLinked
        case .paused: .paused(sharingWith: "Sam")
        case .refused: .refused(sharingWith: "Sam")
        default: .on(sharingWith: "Sam")
        }
    }

    var consent: CallSharing.Consent? {
        guard self == .consent || self == .consentRefused,
              let link = URL(string: "dataline://link?code=sample-sample-sample").flatMap(JoinLink.init)
        else { return nil }
        var consent = CallSharing.Consent(link: link)
        if self == .consentRefused { consent.phase = .failed(.linkDoesNotWork) }
        return consent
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
        default: nil
        }
    }

    var live: CallRecord? {
        guard let culprit else { return nil }
        let start = Date().addingTimeInterval(-600)
        return record(start: start, end: nil, drops: [(self == .slow ? .degraded : .outage, culprit, Date().addingTimeInterval(-40), nil)])
    }

    var finished: CallRecord? {
        guard self == .sent || self == .waiting else { return nil }
        let start = Date(timeIntervalSince1970: 1_798_570_800)
        return record(start: start, end: start.addingTimeInterval(2820), drops: [
            (.outage, .isp, start.addingTimeInterval(848), start.addingTimeInterval(941)),
            (.degraded, .modemOrLine(homeBoxAnswered: true), start.addingTimeInterval(1860), start.addingTimeInterval(1965)),
        ])
    }

    var accepted: Bool { self == .sent }
    var stopped: ReportStatus? { nil }

    private func record(start: Date, end: Date?, drops: [(Incident.Kind, Culprit, Date, Date?)]) -> CallRecord {
        let path = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1"])
        var record = CallWatch(app: "us.zoom.xos", start: start, path: path).record
        record.end = end
        record.incidents = drops.map { Incident(kind: $0.0, start: $0.2, end: $0.3, culprit: $0.1, path: path, beats: [], traces: []) }
        return record
    }
}
#endif
