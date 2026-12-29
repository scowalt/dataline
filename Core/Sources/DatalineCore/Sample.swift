import Foundation

public enum Sample: String, CaseIterable, Sendable {
    case working
    case mobile
    case signIn
    case offline
    case providerDown
    case names
    case slow
    case vpn
    case vpnSignIn
    case vpnBypassed

    public var diagnosis: Diagnosis {
        let portal = URL(string: "http://wifi.bluebottle.example/login")!
        let open = CaptiveEndpoint.allCases.map { CaptiveCheck(endpoint: $0, result: .open) }
        let unreachable = CaptiveEndpoint.allCases.map { CaptiveCheck(endpoint: $0, result: .unreachable) }
        let all = Tally(succeeded: 3, attempted: 3)
        let none = Tally(succeeded: 0, attempted: 3)
        let addresses = Tally(succeeded: 2, attempted: 2)
        let wifi = Link.wifi(name: "Blue Bottle Guest", signalDBm: -61)
        let router = RouterReply.answered(milliseconds: 4)
        let goodQuality = Quality(
            router: LatencyStats(medianMs: 4, jitterMs: 1, lossPercent: 0),
            internet: LatencyStats(medianMs: 18, jitterMs: 3, lossPercent: 0)
        )
        let checkedAt = Date(timeIntervalSince1970: 1_796_220_060)
        let facts: Facts
        var quality: Quality?
        var provider: Provider?
        switch self {
        case .working:
            facts = Facts(link: wifi, gatewayAddress: "192.168.0.1", router: router, captive: open, names: all, internetByAddress: addresses, websites: all)
            quality = goodQuality
            provider = Provider(name: "Comcast Cable Communications, LLC", asn: 7922)
        case .mobile:
            facts = Facts(link: .cellular, gatewayAddress: nil, router: .noGateway, captive: open, names: all, internetByAddress: addresses, websites: all)
            quality = Quality(
                router: nil,
                internet: LatencyStats(medianMs: 28, jitterMs: 8, lossPercent: 0)
            )
            provider = Provider(name: "T-Mobile USA, Inc.", asn: 21928)
        case .signIn:
            facts = Facts(
                link: wifi,
                gatewayAddress: "10.0.0.1",
                router: router,
                captive: CaptiveEndpoint.allCases.map { CaptiveCheck(endpoint: $0, result: .portal(portal)) },
                names: all,
                internetByAddress: Tally(succeeded: 0, attempted: 2),
                websites: none
            )
        case .offline:
            facts = Facts(link: .none, gatewayAddress: nil, router: .noGateway, captive: unreachable, names: none, internetByAddress: Tally(succeeded: 0, attempted: 2), websites: none)
        case .providerDown:
            facts = Facts(link: .wifi(name: "Home", signalDBm: -48), gatewayAddress: "192.168.0.1", router: router, captive: unreachable, names: none, internetByAddress: Tally(succeeded: 0, attempted: 2), websites: none)
        case .names:
            facts = Facts(link: wifi, gatewayAddress: "192.168.0.1", router: router, captive: unreachable, names: none, internetByAddress: addresses, websites: none)
        case .slow:
            facts = Facts(link: .wifi(name: "Hotel Lobby", signalDBm: -79), gatewayAddress: "172.16.0.1", router: .answered(milliseconds: 38), captive: open, names: all, internetByAddress: addresses, websites: all)
            quality = Quality(
                router: LatencyStats(medianMs: 38, jitterMs: 41, lossPercent: 10),
                internet: LatencyStats(medianMs: 340, jitterMs: 62, lossPercent: 10)
            )
        case .vpn:
            facts = Facts(link: .wifi(name: nil, signalDBm: nil), gatewayAddress: "192.168.1.1", router: .answered(milliseconds: 8), captive: open, names: all, internetByAddress: addresses, websites: all, route: .vpn)
            quality = Quality(
                router: LatencyStats(medianMs: 8, jitterMs: 2, lossPercent: 0),
                internet: LatencyStats(medianMs: 620, jitterMs: 61, lossPercent: 0)
            )
            provider = Provider(name: "Honest Networks, LLC", asn: 29852, city: "New York City", shortName: "Honest Networks")
        case .vpnSignIn:
            facts = Facts(link: wifi, gatewayAddress: "10.0.0.1", router: router, captive: unreachable, names: none, internetByAddress: Tally(succeeded: 0, attempted: 2), websites: none, route: .vpn)
        case .vpnBypassed:
            facts = Facts(link: wifi, gatewayAddress: "192.168.0.1", router: router, captive: open, names: all, internetByAddress: addresses, websites: all, route: .vpnBypassed)
            quality = goodQuality
            provider = Provider(name: "Comcast Cable Communications, LLC", asn: 7922, city: "Chicago")
        }
        return Diagnosis(facts: facts, quality: quality, provider: provider, checkedAt: checkedAt)
    }
}
