import Foundation

public struct InterfaceAddress: Sendable, Equatable {
    public var interface: String
    public var address: String

    public init(interface: String, address: String) {
        self.interface = interface
        self.address = address
    }

    static let tunnelPrefixes = ["utun", "ipsec", "ppp", "tun", "tap", "wg"]

    var isTunnel: Bool { Self.tunnelPrefixes.contains { interface.hasPrefix($0) } }

    var isIPv4: Bool { !address.contains(":") }

    var isLinkLocal: Bool { address.hasPrefix("169.254.") }
}

public enum Route: String, Sendable, Equatable, Codable {
    case direct
    case vpnBypassed
    case vpn

    public init(addresses: [InterfaceAddress], internetSource: String?) {
        let tunnels = addresses.filter { $0.isTunnel && $0.isIPv4 && !$0.isLinkLocal }
        guard let internetSource, !tunnels.isEmpty else {
            self = .direct
            return
        }
        if tunnels.contains(where: { $0.address == internetSource }) {
            self = .vpn
        } else {
            self = .vpnBypassed
        }
    }

    public var reportLine: String {
        switch self {
        case .direct: "direct"
        case .vpnBypassed: "VPN on, internet goes direct"
        case .vpn: "through a VPN"
        }
    }
}
