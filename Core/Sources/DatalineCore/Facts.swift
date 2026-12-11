import Foundation

public enum Link: Sendable, Equatable {
    case none
    case wifi(name: String?, signalDBm: Int?)
    case wired
    case cellular
    case other
}

public enum RouterReply: Sendable, Equatable {
    case answered(milliseconds: Double)
    case silent
    case noGateway
}

public struct Tally: Sendable, Equatable {
    public var succeeded: Int
    public var attempted: Int

    public init(succeeded: Int, attempted: Int) {
        self.succeeded = succeeded
        self.attempted = attempted
    }

    public var anySucceeded: Bool { succeeded > 0 }

    public var mostSucceeded: Bool { succeeded * 2 > attempted }
}

public struct Facts: Sendable, Equatable {
    public var link: Link
    public var gatewayAddress: String?
    public var router: RouterReply
    public var captive: [CaptiveCheck]
    public var names: Tally
    public var internetByAddress: Tally
    public var websites: Tally
    public var route: Route

    public init(
        link: Link,
        gatewayAddress: String?,
        router: RouterReply,
        captive: [CaptiveCheck],
        names: Tally,
        internetByAddress: Tally,
        websites: Tally,
        route: Route = .direct
    ) {
        self.link = link
        self.gatewayAddress = gatewayAddress
        self.router = router
        self.captive = captive
        self.names = names
        self.internetByAddress = internetByAddress
        self.websites = websites
        self.route = route
    }

    public var hasRouter: Bool {
        switch link {
        case .wifi, .wired: true
        case .cellular, .none: false
        case .other: gatewayAddress != nil || router != .noGateway
        }
    }

    public var networkName: String {
        switch link {
        case .none: "No network"
        case .wifi(let name?, _): name
        case .wifi(nil, _): "Wi‑Fi"
        case .wired: "Ethernet"
        case .cellular: "Mobile data"
        case .other: "Network"
        }
    }
}
