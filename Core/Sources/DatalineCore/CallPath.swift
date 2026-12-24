import Foundation

public enum Leg: String, Sendable, CaseIterable, Codable {
    case router
    case homeBox
    case ispEdge
    case internet
}

public struct TraceHop: Sendable, Equatable, Codable {
    public var ttl: Int
    public var address: String?
    public var milliseconds: Double?

    public init(ttl: Int, address: String?, milliseconds: Double?) {
        self.ttl = ttl
        self.address = address
        self.milliseconds = milliseconds
    }
}

public struct Trace: Sendable, Equatable, Codable {
    public var time: Date
    public var target: String
    public var hops: [TraceHop]

    public init(time: Date, target: String, hops: [TraceHop]) {
        self.time = time
        self.target = target
        self.hops = hops
    }
}

public struct PathMap: Sendable, Equatable, Codable {
    public struct Edge: Sendable, Equatable, Codable {
        public var address: String
        public var ttl: Int

        public init(address: String, ttl: Int) {
            self.address = address
            self.ttl = ttl
        }
    }

    public static let cableModemAddress = "192.168.100.1"

    public var router: String?
    public var homeBox: String?
    public var ispEdge: Edge?
    public var internet: [String]
    public var answeredWhileHealthy: Set<Leg>
    public var isPhoneHotspot: Bool

    public init(router: String?, homeBox: String?, ispEdge: Edge?, internet: [String], answeredWhileHealthy: Set<Leg> = [], isPhoneHotspot: Bool = false) {
        self.router = router
        self.homeBox = homeBox
        self.ispEdge = ispEdge
        self.internet = internet
        self.answeredWhileHealthy = answeredWhileHealthy
        self.isPhoneHotspot = isPhoneHotspot
    }

    public static func isPhoneHotspot(gateway: String?, isExpensive: Bool) -> Bool {
        let octets = gateway?.split(separator: ".").compactMap { UInt8($0) } ?? []
        return isExpensive || (octets.count == 4 && octets.starts(with: [172, 20, 10]) && octets[3] < 16)
    }

    public init(gateway: String?, hops: [TraceHop], modemAnswered: Bool, internet: [String]) {
        var homeBox = modemAnswered && gateway != Self.cableModemAddress ? Self.cableModemAddress : nil
        var ispEdge: Edge?
        for hop in hops.sorted(by: { $0.ttl < $1.ttl }) where hop.ttl > 1 && gateway != nil {
            guard let address = hop.address, address != gateway, !internet.contains(address) else { continue }
            if address.hasPrefix("192.168.") {
                homeBox = homeBox ?? address
            } else {
                ispEdge = Edge(address: address, ttl: hop.ttl)
                break
            }
        }
        self.init(router: gateway, homeBox: homeBox, ispEdge: ispEdge, internet: internet)
    }

    public func address(of leg: Leg, target: Int) -> String? {
        switch leg {
        case .router: router
        case .homeBox: homeBox
        case .ispEdge: ispEdge?.address
        case .internet: internet.indices.contains(target) ? internet[target] : nil
        }
    }
}

public enum Reply: Sendable, Equatable, Codable {
    case answered(milliseconds: Double)
    case silent
    case notProbed

    public init(milliseconds: Double?) {
        self = milliseconds.map { .answered(milliseconds: $0) } ?? .silent
    }

    public var milliseconds: Double? {
        if case .answered(let milliseconds) = self { milliseconds } else { nil }
    }
}

public struct WiFiReading: Sendable, Equatable, Codable {
    public var signalDBm: Int
    public var noiseDBm: Int?
    public var linkRateMbps: Double?
    public var channel: Int?

    public init(signalDBm: Int, noiseDBm: Int? = nil, linkRateMbps: Double? = nil, channel: Int? = nil) {
        self.signalDBm = signalDBm
        self.noiseDBm = noiseDBm
        self.linkRateMbps = linkRateMbps
        self.channel = channel
    }
}

public enum LinkReading: Sendable, Equatable, Codable {
    case wifi(WiFiReading)
    case wired
    case disconnected
    case off

    var isJoined: Bool {
        switch self {
        case .wifi, .wired: true
        case .disconnected, .off: false
        }
    }

    var reading: WiFiReading? {
        if case .wifi(let reading) = self { reading } else { nil }
    }
}

public struct Beat: Sendable, Equatable, Codable {
    public var time: Date
    public var link: LinkReading
    public var route: Route
    public var router: Reply
    public var homeBox: Reply
    public var ispEdge: Reply
    public var internet: [Reply]

    public init(time: Date, link: LinkReading, route: Route, router: Reply, homeBox: Reply, ispEdge: Reply, internet: [Reply]) {
        self.time = time
        self.link = link
        self.route = route
        self.router = router
        self.homeBox = homeBox
        self.ispEdge = ispEdge
        self.internet = internet
    }

    public func replies(of leg: Leg) -> [Reply] {
        switch leg {
        case .router: [router]
        case .homeBox: [homeBox]
        case .ispEdge: [ispEdge]
        case .internet: internet
        }
    }

    var internetSilent: Bool { internet.allSatisfy { $0.milliseconds == nil } }
}
