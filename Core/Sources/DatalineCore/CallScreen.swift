import Foundation

public enum ReportStatus: Sendable, Equatable {
    case sent
    case waiting
    case rejected
    case linkRefused
    case sharingOff

    public func sentence(sharingWith name: String) -> String {
        switch self {
        case .sent: "\(name) has the report and will help with what to try."
        case .waiting: "The report hasn't reached \(name) yet. dataline keeps trying on its own."
        case .rejected: "The report couldn't be sent to \(name). Tell them what happened."
        case .linkRefused: "The report wasn't sent, because the link to \(name) stopped working."
        case .sharingOff: "Sharing is off, so the report wasn't sent."
        }
    }
}

public struct ChainLink: Sendable, Equatable {
    public var hop: Hop
    public var state: HopState

    public init(_ hop: Hop, _ state: HopState) {
        self.hop = hop
        self.state = state
    }
}

public struct Drop: Sendable, Equatable {
    public var kind: Incident.Kind
    public var culprit: Culprit
    public var start: Date
    public var lostCable: Bool

    public init(kind: Incident.Kind, culprit: Culprit, start: Date, lostCable: Bool = false) {
        self.kind = kind
        self.culprit = culprit
        self.start = start
        self.lostCable = lostCable
    }

    public func headline(at now: Date) -> String {
        let ago = Self.ago(now.timeIntervalSince(start))
        return switch kind {
        case .outage: "Your internet dropped \(ago)"
        case .degraded: "Your internet got too slow for video \(ago)"
        }
    }

    public var explanation: String {
        let slow = kind == .degraded
        if lostCable { return slow ? "Your Mac keeps losing its wired connection." : "Your Mac lost its wired connection." }
        return switch culprit {
        case .wifi:
            slow ? "Your Wi‑Fi signal is too weak for video here." : "Your Wi‑Fi signal got too weak."
        case .wifiOrRouter:
            slow
                ? "Your Mac keeps losing its Wi‑Fi although the signal is strong. It may be your router, or the Wi‑Fi itself."
                : "Your Mac lost its Wi‑Fi although the signal was strong. Your router may have restarted, or the Wi‑Fi itself failed."
        case .router:
            slow ? "Your router is answering too slowly." : "Your router stopped answering."
        case .modemOrLine, .isp:
            slow ? "Your router works, but the internet past it is too slow." : "Your router works, but the internet past it doesn't."
        case .undetermined(.noHealthyBaseline):
            "The internet was already down when the call started, so dataline can't tell where it stops."
        case .undetermined(.routerNeverAnswered):
            "Your router never answers dataline's checks, so dataline can't tell where the trouble is."
        case .undetermined(.ispEdgeUnknown):
            "Your router answers, but dataline can't tell where past it the trouble is."
        case .undetermined(.vpn):
            "A VPN hides the path, so dataline can't tell where the trouble is."
        }
    }

    public var firstStep: String? {
        if lostCable { return "Check the network cable first: unplug it, plug it back in, and see that your router has power." }
        return switch culprit {
        case .wifi: "Move closer to your router."
        case .undetermined(.vpn): "Turn off your VPN."
        default: nil
        }
    }

    public var hotspotStep: String {
        let step = "Turn on Personal Hotspot on your iPhone, then pick it here. If Zoom doesn't reconnect, rejoin the call."
        return firstStep == nil ? step : "Still stuck? \(step)"
    }

    public var chain: [ChainLink] {
        switch culprit {
        case .wifi, .wifiOrRouter, .router:
            [ChainLink(.device, .ok), ChainLink(.router, .broken), ChainLink(.internet, .unchecked)]
        case .modemOrLine, .isp, .undetermined(.ispEdgeUnknown):
            [ChainLink(.device, .ok), ChainLink(.router, .ok), ChainLink(.internet, .broken)]
        case .undetermined(.noHealthyBaseline), .undetermined(.routerNeverAnswered), .undetermined(.vpn):
            [ChainLink(.device, .ok), ChainLink(.internet, .broken)]
        }
    }

    static func ago(_ seconds: Double) -> String {
        let seconds = Int(max(seconds, 0))
        if seconds < 5 { return "just now" }
        if seconds < 60 { return "\(seconds) seconds ago" }
        let minutes = seconds / 60
        if minutes < 60 { return minutes == 1 ? "1 minute ago" : "\(minutes) minutes ago" }
        let hours = minutes / 60
        return hours == 1 ? "1 hour ago" : "\(hours) hours ago"
    }
}

public struct CallSummary: Sendable, Equatable {
    public struct Row: Sendable, Equatable, Identifiable {
        public var start: Date
        public var seconds: Double
        public var kind: Incident.Kind

        public var id: Date { start }

        public var label: String {
            switch kind {
            case .outage: "No internet"
            case .degraded: "Too slow for video"
            }
        }

        public var duration: String {
            let total = max(Int(seconds.rounded()), 1)
            if total < 60 { return "\(total) s" }
            if total < 3600 { return total % 60 == 0 ? "\(total / 60) min" : "\(total / 60) min \(total % 60) s" }
            let minutes = total / 60 % 60
            return minutes == 0 ? "\(total / 3600) h" : "\(total / 3600) h \(minutes) min"
        }
    }

    public var start: Date
    public var end: Date
    public var rows: [Row]
    public var causes: [String]

    public var headline: String {
        let times = switch rows.count {
        case 1: "once"
        case 2: "twice"
        default: "\(rows.count) times"
        }
        let kinds = Set(rows.map(\.kind))
        if kinds == [.outage] { return "Your internet dropped \(times)" }
        if kinds == [.degraded] { return "Your internet got too slow for video \(times)" }
        return "Your internet had trouble \(times)"
    }

    public var cause: String {
        let sentences = Set(causes)
        guard sentences.count == 1, let only = sentences.first else { return "It didn't have the same cause every time." }
        return only
    }

    static func sentence(_ culprit: Culprit, lostCable: Bool) -> String {
        if lostCable { return "Your Mac lost its wired connection, so check the cable first." }
        return switch culprit {
        case .wifi: "Your Wi‑Fi signal was too weak."
        case .wifiOrRouter: "Your Mac lost its Wi‑Fi although the signal was strong, so it was your router or the Wi‑Fi itself."
        case .router: "The trouble was at your router."
        case .modemOrLine(homeBoxAnswered: nil): "It wasn't your Wi‑Fi. It was past that, at the modem, the line or your internet provider."
        case .modemOrLine, .isp: "It wasn't your Wi‑Fi or router."
        case .undetermined(.noHealthyBaseline): "The internet was already down when the call started, so dataline couldn't tell where it stopped."
        case .undetermined(.routerNeverAnswered): "Your router doesn't answer dataline's checks, so dataline couldn't tell where the trouble was."
        case .undetermined(.ispEdgeUnknown): "dataline couldn't tell where past your router the trouble was."
        case .undetermined(.vpn): "A VPN hid the path, so dataline couldn't tell where the trouble was."
        }
    }
}

public enum CallScreen: Sendable, Equatable {
    case during(Drop)
    case after(CallSummary, ReportStatus)

    public init?(call: CallRecord, report: ReportStatus) {
        guard let end = call.end else {
            guard let open = call.incidents.last, open.end == nil else { return nil }
            self = .during(Drop(kind: open.kind, culprit: open.culprit, start: open.start, lostCable: open.lostCable))
            return
        }
        guard !call.incidents.isEmpty else { return nil }
        let rows = call.incidents.map { CallSummary.Row(start: $0.start, seconds: ($0.end ?? end).timeIntervalSince($0.start), kind: $0.kind) }
        self = .after(CallSummary(start: call.start, end: end, rows: rows, causes: call.incidents.map { CallSummary.sentence($0.culprit, lostCable: $0.lostCable) }), report)
    }
}
