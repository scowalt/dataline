import Foundation

public enum CallSample: String, CaseIterable, Sendable {
    case consent
    case consentRefused
    case before
    case wifiWeak
    case wifiInterference
    case wifiOrRouter
    case wifiOrRouterConnected
    case routerRestart
    case routerOnCable
    case cableLost
    case modemAnswered
    case modemSilent
    case modemUnknown
    case isp
    case slow
    case cantTellYet
    case noBaseline
    case routerSilent
    case ispEdgeUnknown
    case vpn
    case phoneHotspot
    case movedToHotspot
    case sent
    case waiting
    case sentLong
    case paused
    case refused

    private struct Radio {
        var signalDBm = -50
        var lost = false
        var wired = false
    }

    public var state: SharingState {
        switch self {
        case .consent, .consentRefused: .notLinked
        case .paused: .paused(sharingWith: "Sam")
        case .refused: .refused(sharingWith: "Sam")
        default: .on(sharingWith: "Sam")
        }
    }

    private var drop: (culprit: Culprit, radio: Radio)? {
        switch self {
        case .wifiWeak: (.wifi, Radio(signalDBm: -82))
        case .wifiInterference: (.wifi, Radio())
        case .wifiOrRouter: (.wifiOrRouter, Radio(lost: true))
        case .wifiOrRouterConnected: (.wifiOrRouter, Radio())
        case .routerRestart: (.router, Radio(lost: true))
        case .routerOnCable: (.router, Radio(wired: true))
        case .cableLost: (.router, Radio(lost: true, wired: true))
        case .modemAnswered: (.modemOrLine(homeBoxAnswered: true), Radio())
        case .modemSilent: (.modemOrLine(homeBoxAnswered: false), Radio())
        case .modemUnknown: (.modemOrLine(homeBoxAnswered: nil), Radio())
        case .isp, .slow: (.isp, Radio())
        case .cantTellYet: (.undetermined(.notEnoughEvidence), Radio())
        case .noBaseline: (.undetermined(.noHealthyBaseline), Radio())
        case .routerSilent: (.undetermined(.routerNeverAnswered), Radio())
        case .ispEdgeUnknown: (.undetermined(.ispEdgeUnknown), Radio())
        case .vpn: (.undetermined(.vpn), Radio())
        case .phoneHotspot: (.undetermined(.phoneHotspot), Radio())
        case .movedToHotspot: (.isp, Radio())
        case .consent, .consentRefused, .before, .sent, .waiting, .sentLong, .paused, .refused: nil
        }
    }

    public var live: CallRecord? {
        guard let drop else { return nil }
        let now = Date()
        let incident = Self.incident(self == .slow ? .degraded : .outage, drop.culprit, drop.radio, from: now.addingTimeInterval(-40), to: nil)
        var record = Self.record(start: now.addingTimeInterval(-600), end: nil, incidents: [incident])
        record.path.isPhoneHotspot = self == .movedToHotspot || self == .phoneHotspot
        return record
    }

    public var finished: CallRecord? {
        let start = Date(timeIntervalSince1970: 1_798_570_800)
        if self == .sentLong {
            let causes: [Culprit] = [.isp, .wifi, .wifiOrRouter, .router, .undetermined(.notEnoughEvidence), .modemOrLine(homeBoxAnswered: nil)]
            return Self.record(start: start, end: start.addingTimeInterval(2820), incidents: causes.enumerated().map { index, culprit in
                let began = start.addingTimeInterval(Double(300 + index * 400))
                return Self.incident(.outage, culprit, Radio(), from: began, to: began.addingTimeInterval(93))
            })
        }
        guard self == .sent || self == .waiting else { return nil }
        return Self.record(start: start, end: start.addingTimeInterval(2820), incidents: [
            Self.incident(.outage, .isp, Radio(), from: start.addingTimeInterval(848), to: start.addingTimeInterval(941)),
            Self.incident(.degraded, .modemOrLine(homeBoxAnswered: true), Radio(), from: start.addingTimeInterval(1860), to: start.addingTimeInterval(1965)),
        ])
    }

    private static let path = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1"])

    private static func incident(_ kind: Incident.Kind, _ culprit: Culprit, _ radio: Radio, from start: Date, to end: Date?) -> Incident {
        let beats = (-10..<10).map { second in
            let before = second < 0
            let signal = before ? -50 : radio.signalDBm
            let link: LinkReading = !before && radio.lost ? .disconnected : radio.wired ? .wired : .wifi(WiFiReading(signalDBm: signal))
            let internet: Reply = before ? .answered(milliseconds: 20) : .silent
            return Beat(time: start.addingTimeInterval(Double(second)), link: link, route: .direct, router: .notProbed, homeBox: .notProbed, ispEdge: .notProbed, internet: [internet])
        }
        return Incident(kind: kind, start: start, end: end, culprit: culprit, path: path, beats: beats, traces: [])
    }

    private static func record(start: Date, end: Date?, incidents: [Incident]) -> CallRecord {
        var record = CallWatch(app: "us.zoom.xos", start: start, path: path).record
        record.end = end
        record.incidents = incidents
        record.medium = .wifi
        return record
    }
}
