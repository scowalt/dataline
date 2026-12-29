import Foundation

public enum Verdict: Sendable, Equatable {
    case offline
    case signInNeeded(portal: URL?)
    case vpnMayBlockSignIn(portal: URL?)
    case routerSilent
    case providerDown
    case namesNotResolving
    case websitesBlocked
    case slow
    case working

    public init(facts: Facts, quality: Quality?) {
        if facts.link == .none {
            self = .offline
        } else if case .wifi = facts.link, facts.route == .vpn,
                  !facts.websites.anySucceeded || facts.portalBlocksWebsites {
            self = .vpnMayBlockSignIn(portal: facts.captive.portalURL)
        } else if facts.portalBlocksWebsites {
            self = .signInNeeded(portal: facts.captive.portalURL)
        } else if facts.websites.anySucceeded && facts.names.mostSucceeded {
            self = quality?.grade == .poor ? .slow : .working
        } else if !facts.internetByAddress.anySucceeded && !facts.captive.anyOpen && !facts.websites.anySucceeded {
            self = facts.router == .silent && !facts.names.anySucceeded ? .routerSilent : .providerDown
        } else if !facts.names.mostSucceeded {
            self = .namesNotResolving
        } else {
            self = .websitesBlocked
        }
    }

    public var isWorking: Bool { self == .working || self == .slow }
}

public enum Hop: String, Sendable, CaseIterable {
    case device
    case router
    case signIn
    case internet

    public var label: String {
        switch self {
        case .device: "This device"
        case .router: "Router"
        case .signIn: "Sign‑in"
        case .internet: "Internet"
        }
    }
}

public enum HopState: Sendable, Equatable {
    case ok
    case broken
    case unchecked
}

extension Verdict {
    public var brokenHop: Hop? {
        switch self {
        case .offline: .device
        case .routerSilent: .router
        case .signInNeeded, .vpnMayBlockSignIn: .signIn
        case .providerDown, .namesNotResolving, .websitesBlocked: .internet
        case .slow, .working: nil
        }
    }

    public func hops(for facts: Facts) -> [Hop] {
        var result: [Hop] = [.device]
        if facts.hasRouter || self == .routerSilent {
            result.append(.router)
        }
        if brokenHop == .signIn {
            result.append(.signIn)
        }
        result.append(.internet)
        return result
    }

    public func state(of hop: Hop) -> HopState {
        guard let broken = brokenHop else { return .ok }
        let order = Hop.allCases
        let index = order.firstIndex(of: hop)!
        let brokenIndex = order.firstIndex(of: broken)!
        if index < brokenIndex { return .ok }
        return index == brokenIndex ? .broken : .unchecked
    }
}

extension Facts {
    var portalBlocksWebsites: Bool {
        let someWebsitesFail = websites.succeeded < websites.attempted
        return someWebsitesFail && (captive.severalSayPortal || captive.portalURL != nil)
    }
}
