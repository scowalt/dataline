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
    public var link: Medium?
    public var linkLost: Bool?
    public var signalWasWeak: Bool?
    public var isOnHotspot: Bool

    public init(kind: Incident.Kind, culprit: Culprit, start: Date, link: Medium? = .wifi, linkLost: Bool? = false, signalWasWeak: Bool? = false, isOnHotspot: Bool = false) {
        self.kind = kind
        self.culprit = culprit
        self.start = start
        self.link = link
        self.linkLost = linkLost
        self.signalWasWeak = signalWasWeak
        self.isOnHotspot = isOnHotspot
    }

    init(_ incident: Incident, onCall medium: Medium?, isOnHotspot: Bool = false) {
        self.init(
            kind: incident.kind,
            culprit: incident.culprit,
            start: incident.start,
            link: incident.medium ?? medium,
            linkLost: incident.linkLost,
            signalWasWeak: incident.signalWasWeak,
            isOnHotspot: isOnHotspot
        )
    }

    var wasOnHotspot: Bool { culprit == .undetermined(.phoneHotspot) }

    private var movedToHotspot: Bool { isOnHotspot && !wasOnHotspot }

    var lostCable: Bool { culprit == .router && link == .wired && linkLost != false }

    var routerRestarted: Bool { culprit == .router && link == .wifi }

    var detail: Int {
        switch culprit {
        case .undetermined(.notEnoughEvidence), .undetermined(.noHealthyBaseline): 0
        case .undetermined, .wifiOrRouter: 1
        case .wifi, .router, .modemOrLine, .isp: 2
        }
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
        if movedToHotspot {
            return slow ? "Your home internet was too slow. You're on your phone's hotspot now." : "Your home internet dropped. You're on your phone's hotspot now."
        }
        if lostCable {
            if linkLost == nil { return "The trouble may be with your network cable or router." }
            return slow ? "Your Mac keeps losing its wired connection." : "Your Mac lost its wired connection."
        }
        if routerRestarted { return "Your router seems to have restarted or lost power." }
        return switch culprit {
        case .wifi where signalWasWeak == true:
            slow ? "Your Wi‑Fi signal is too weak for video here." : "Your Wi‑Fi signal got too weak."
        case .wifi:
            slow ? "Interference may be slowing down your Wi‑Fi." : "Interference may have interrupted your Wi‑Fi."
        case .wifiOrRouter where linkLost == nil || link == nil:
            "dataline can't tell whether the trouble is with your Wi‑Fi or your router."
        case .wifiOrRouter where linkLost == false:
            slow
                ? "Your Mac was on Wi‑Fi, but getting through your router was unreliable. It may be the router or the Wi‑Fi."
                : "Your Mac was still on Wi‑Fi when nothing got through your router. It may be the router or the Wi‑Fi."
        case .wifiOrRouter where signalWasWeak == true:
            "Your Mac lost its Wi‑Fi where the signal is weak. It may be your router, or the weak signal."
        case .wifiOrRouter where signalWasWeak == nil:
            "Your Mac lost its Wi‑Fi. It may be your router or the Wi‑Fi signal."
        case .wifiOrRouter:
            slow
                ? "Your Mac keeps losing its Wi‑Fi although the signal is strong. It may be your router, or the Wi‑Fi itself."
                : "Your Mac lost its Wi‑Fi although the signal was strong. Your router may be restarting, or the Wi‑Fi itself failed."
        case .router:
            slow ? "Your router is answering too slowly." : "Your router stopped answering."
        case .modemOrLine, .isp:
            slow ? "Your router answers, but the internet past it is too slow." : "Your router answers, but the internet past it doesn't."
        case .undetermined(.notEnoughEvidence):
            "dataline can't tell yet where the trouble is."
        case .undetermined(.noHealthyBaseline):
            "The internet hasn't worked since this call started, so dataline can't tell where it stops."
        case .undetermined(.routerNeverAnswered):
            "Your router never answers dataline's checks, so dataline can't tell where the trouble is."
        case .undetermined(.ispEdgeUnknown):
            "Your router answers, but dataline can't tell where past it the trouble is."
        case .undetermined(.vpn):
            "A VPN hides the path, so dataline can't tell where the trouble is."
        case .undetermined(.phoneHotspot):
            slow ? "Your phone's connection is the trouble: it's too slow for video." : "Your phone's connection is the trouble: nothing is getting through your hotspot."
        }
    }

    public var recovery: Fix {
        let home = "If your home Wi‑Fi works again, switch back to it in Wi‑Fi settings."
        if movedToHotspot {
            let title = kind == .outage ? "Give Zoom a moment to reconnect" : "Check Zoom on your hotspot"
            return Fix(title, "If the call still cuts out, move your phone to a spot with better reception. \(home)")
        }
        if wasOnHotspot { return Fix("Move your phone to a spot with better reception", home) }

        let hotspot = "Turn on Personal Hotspot on your iPhone, then choose it in Wi‑Fi settings."
        let fallback = "Still stuck? \(hotspot)"
        if lostCable {
            return Fix("Reconnect your network cable", "Unplug it and plug it back in. Check that your router has power. \(fallback)")
        }
        if routerRestarted {
            return Fix("Try your phone's hotspot", "\(hotspot) Once you're back on Zoom, check that your router has power and give it a few minutes.")
        }
        if culprit == .wifi || (culprit == .wifiOrRouter && signalWasWeak == true) {
            return Fix("Move closer to your router", fallback)
        }
        if culprit == .undetermined(.vpn) {
            return Fix("Try Zoom without your VPN", "If you're allowed to disconnect, turn off your VPN. \(fallback)")
        }
        if kind == .degraded { return Fix("Pause big downloads and backups", fallback) }
        return Fix("Try your phone's hotspot", hotspot)
    }

    public var chain: [ChainLink] {
        switch culprit {
        case .undetermined(.phoneHotspot):
            [ChainLink(.device, .ok), ChainLink(.internet, .broken)]
        case .wifi, .wifiOrRouter, .router:
            [ChainLink(.device, .ok), ChainLink(.router, .broken), ChainLink(.internet, .unchecked)]
        case .modemOrLine, .isp, .undetermined(.ispEdgeUnknown):
            [ChainLink(.device, .ok), ChainLink(.router, .ok), ChainLink(.internet, .broken)]
        case .undetermined:
            [ChainLink(.device, .ok), ChainLink(.router, .unchecked), ChainLink(.internet, .broken)]
        }
    }

    var cause: String {
        if lostCable { return "Your Mac lost its wired connection, so check the cable first." }
        if routerRestarted { return "Your router seems to have restarted or lost power." }
        return switch culprit {
        case .wifi where signalWasWeak == true: "Your Wi‑Fi signal was too weak."
        case .wifi: "Your Wi‑Fi had interference."
        case .wifiOrRouter where linkLost == false: "Your Mac stayed on Wi‑Fi but couldn't get through your router, so it was your router or the Wi‑Fi itself."
        case .wifiOrRouter where signalWasWeak == true: "Your Mac lost its Wi‑Fi where the signal is weak, so it was your router or the weak signal."
        case .wifiOrRouter: "Your Mac lost its Wi‑Fi although the signal was strong, so it was your router or the Wi‑Fi itself."
        case .router: "The trouble was at your router."
        case .modemOrLine, .isp: "The trouble looks to be past your router."
        case .undetermined(.notEnoughEvidence): "The drop was too short or the signs too mixed for dataline to tell where it was."
        case .undetermined(.noHealthyBaseline): "The internet never worked during the call, so dataline couldn't tell where it stopped."
        case .undetermined(.routerNeverAnswered): "Your router doesn't answer dataline's checks, so dataline couldn't tell where the trouble was."
        case .undetermined(.ispEdgeUnknown): "dataline couldn't tell where past your router the trouble was."
        case .undetermined(.vpn): "A VPN hid the path, so dataline couldn't tell where the trouble was."
        case .undetermined(.phoneHotspot): "You were on your phone's hotspot, so your phone's connection was the trouble."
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

public struct SteadyDrop: Sendable, Equatable {
    public static let holdSeconds: TimeInterval = 8

    private var shown: Drop
    private var waiting: Drop?
    private var waitingSince = Date.distantPast

    public init(_ drop: Drop) {
        shown = drop
    }

    public mutating func take(_ drop: Drop, at now: Date) {
        shown = self.drop(at: now)
        if drop.start != shown.start || drop.kind != shown.kind || drop.detail > shown.detail || drop.isOnHotspot != shown.isOnHotspot {
            shown = drop
            waiting = nil
        } else if drop == shown {
            waiting = nil
        } else if drop != waiting {
            waiting = drop
            waitingSince = now
        }
    }

    public func drop(at now: Date) -> Drop {
        guard let waiting, now.timeIntervalSince(waitingSince) >= Self.holdSeconds else { return shown }
        return waiting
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
    public var drops: [Drop]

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
        let home = drops.filter { !$0.wasOnHotspot }
        if home.isEmpty { return drops.first?.cause ?? "" }
        let cause = Self.shared(by: home)
        return home.count == drops.count ? cause : "\(cause) On your phone's hotspot, your phone's connection was the trouble."
    }

    private static func shared(by drops: [Drop]) -> String {
        let sentences = Set(drops.map(\.cause))
        if sentences.count == 1, let only = sentences.first { return only }
        let unplaced = drops.contains { if case .undetermined = $0.culprit { true } else { false } }
        return unplaced ? "dataline couldn't tell the cause of every drop." : "It didn't have the same cause every time."
    }
}

public enum CallScreen: Sendable, Equatable {
    case during(Drop)
    case after(CallSummary, ReportStatus)

    public init?(call: CallRecord, report: ReportStatus) {
        guard let end = call.end else {
            guard let open = call.incidents.last, open.end == nil else { return nil }
            self = .during(Drop(open, onCall: call.medium, isOnHotspot: call.path.isPhoneHotspot))
            return
        }
        guard !call.incidents.isEmpty else { return nil }
        let rows = call.incidents.map { CallSummary.Row(start: $0.start, seconds: ($0.end ?? end).timeIntervalSince($0.start), kind: $0.kind) }
        self = .after(CallSummary(start: call.start, end: end, rows: rows, drops: call.incidents.map { Drop($0, onCall: call.medium) }), report)
    }
}
