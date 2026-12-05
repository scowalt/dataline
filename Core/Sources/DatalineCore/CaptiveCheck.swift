import Foundation

public enum CaptiveEndpoint: String, Sendable, CaseIterable {
    case apple
    case google
    case microsoft
    case firefox
    case ubuntu

    public var url: URL {
        switch self {
        case .apple: URL(string: "http://captive.apple.com/hotspot-detect.html")!
        case .google: URL(string: "http://connectivitycheck.gstatic.com/generate_204")!
        case .microsoft: URL(string: "http://www.msftconnecttest.com/connecttest.txt")!
        case .firefox: URL(string: "http://detectportal.firefox.com/success.txt")!
        case .ubuntu: URL(string: "http://connectivity-check.ubuntu.com/")!
        }
    }

    public var label: String {
        switch self {
        case .apple: "Apple"
        case .google: "Google"
        case .microsoft: "Microsoft"
        case .firefox: "Firefox"
        case .ubuntu: "Ubuntu"
        }
    }

    public func classify(status: Int, location: String?, body: Data) -> CaptiveResult {
        if (300...399).contains(status) {
            let target = location.flatMap { URL(string: $0, relativeTo: url)?.absoluteURL }
            return .portal(target.flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil })
        }
        if status >= 400 {
            return .unreachable
        }
        let text = String(decoding: body, as: UTF8.self)
        let expected = switch self {
        case .apple: status == 200 && text.contains("<TITLE>Success</TITLE>")
        case .google: status == 204
        case .microsoft: status == 200 && text.hasPrefix("Microsoft Connect Test")
        case .firefox: status == 200 && text.hasPrefix("success")
        case .ubuntu: status == 204
        }
        return expected ? .open : .portal(nil)
    }
}

public enum CaptiveResult: Sendable, Equatable {
    case open
    case portal(URL?)
    case unreachable
}

public struct CaptiveCheck: Sendable, Equatable {
    public var endpoint: CaptiveEndpoint
    public var result: CaptiveResult

    public init(endpoint: CaptiveEndpoint, result: CaptiveResult) {
        self.endpoint = endpoint
        self.result = result
    }
}

extension [CaptiveCheck] {
    static let votesForPortal = 2

    var portalVotes: Int {
        filter { if case .portal = $0.result { true } else { false } }.count
    }

    var portalURL: URL? {
        lazy.compactMap { if case .portal(let url) = $0.result { url } else { nil } }.first
    }

    var severalSayPortal: Bool { portalVotes >= Self.votesForPortal }

    var anyOpen: Bool { contains { $0.result == .open } }
}
