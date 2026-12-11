import Foundation

public struct Diagnosis: Sendable, Equatable {
    public var facts: Facts
    public var quality: Quality?
    public var provider: Provider?
    public var checkedAt: Date

    public init(facts: Facts, quality: Quality?, provider: Provider? = nil, checkedAt: Date) {
        self.facts = facts
        self.quality = quality
        self.provider = provider
        self.checkedAt = checkedAt
    }

    public var verdict: Verdict { Verdict(facts: facts, quality: quality) }

    public func report(platform: Platform) -> String {
        let advice = Advice(verdict: verdict, platform: platform, onMobileData: facts.link == .cellular, route: facts.route)
        var lines = [
            "dataline report",
            "Checked: \(checkedAt.formatted(.iso8601))",
            "Network: \(facts.networkName)",
            "Verdict: \(advice.headline)",
            "",
            "Route: \(facts.route.reportLine)",
            "Router: \(routerLine)",
            "Sign‑in check: " + facts.captive.map { "\($0.endpoint.label) \(Self.describe($0.result))" }.joined(separator: ", "),
            "Name lookups: \(facts.names.succeeded) of \(facts.names.attempted)",
            "Internet by address: \(facts.internetByAddress.succeeded) of \(facts.internetByAddress.attempted)",
            "Secure websites: \(facts.websites.succeeded) of \(facts.websites.attempted)",
        ]
        if case .wifi(_, let signal?) = facts.link {
            lines.insert("Signal: \(signal) dBm", at: 3)
        }
        if let provider {
            let asn = provider.asn.map { " (AS\($0))" } ?? ""
            let city = provider.city.map { ", \($0)" } ?? ""
            lines.insert("Provider: \(provider.name)\(asn)\(city)", at: 3)
        }
        if let internet = quality?.internet {
            lines.append("Internet latency: \(Self.ms(internet.medianMs)), jitter \(Self.ms(internet.jitterMs)), loss \(Self.percent(internet.lossPercent))")
        }
        if let router = quality?.router {
            lines.append("Router latency: \(Self.ms(router.medianMs)), loss \(Self.percent(router.lossPercent))")
        }
        return lines.joined(separator: "\n")
    }

    private var routerLine: String {
        let address = facts.gatewayAddress ?? "not found"
        return switch facts.router {
        case .answered(let ms): "\(address) answered in \(Self.ms(ms))"
        case .silent: "\(address) didn't answer"
        case .noGateway: "no router address"
        }
    }

    static func describe(_ result: CaptiveResult) -> String {
        switch result {
        case .open: "open"
        case .portal(let url?): "sign‑in page at \(url.absoluteString)"
        case .portal(nil): "sign‑in page"
        case .unreachable: "unreachable"
        }
    }

    public static func ms(_ value: Double) -> String { "\(Int(value.rounded())) ms" }

    public static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }
}
