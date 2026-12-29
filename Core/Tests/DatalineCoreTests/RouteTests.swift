import Foundation
import Testing
@testable import DatalineCore

let wifiAddresses = [
    InterfaceAddress(interface: "lo0", address: "127.0.0.1"),
    InterfaceAddress(interface: "en0", address: "192.168.1.23"),
    InterfaceAddress(interface: "en0", address: "fe80::1c2b:3d4e:5f60:7182%en0"),
    InterfaceAddress(interface: "utun0", address: "fe80::a1b2:c3d4:e5f6:1%utun0"),
    InterfaceAddress(interface: "utun1", address: "fe80::a1b2:c3d4:e5f6:2%utun1"),
]

let tailscale = [
    InterfaceAddress(interface: "utun4", address: "100.101.102.103"),
    InterfaceAddress(interface: "utun4", address: "fd7a:115c:a1e0::1"),
]

@Suite struct RouteTests {
    @Test func systemTunnelsWithOnlyLinkLocalAddressesAreNotAVPN() {
        #expect(Route(addresses: wifiAddresses, internetSource: "192.168.1.23") == .direct)
    }

    @Test func exitNodeCarriesInternetTraffic() {
        #expect(Route(addresses: wifiAddresses + tailscale, internetSource: "100.101.102.103") == .vpn)
    }

    @Test func tailscaleWithoutExitNodeLeavesInternetDirect() {
        #expect(Route(addresses: wifiAddresses + tailscale, internetSource: "192.168.1.23") == .vpnBypassed)
    }

    @Test func exitNodeMayHideWiFiSignIn() {
        var down = Sample.providerDown.diagnosis
        down.facts.route = Route(addresses: wifiAddresses + tailscale, internetSource: "100.101.102.103")
        let advice = Advice(verdict: down.verdict, platform: .iOS, route: down.facts.route)
        #expect(advice.headline == "Your VPN may be blocking Wi‑Fi sign‑in")
        #expect(advice.explanation.contains("Tailscale"))
        #expect(advice.explanation.contains("Exit Node → None"))
        #expect(advice.primary?.action == .openSignIn(nil))
        #expect(down.verdict.hops(for: down.facts) == [.device, .router, .signIn, .internet])
        #expect(down.verdict.brokenHop == .signIn)
        #expect(down.report(platform: .macOS).contains("Verdict: Your VPN may be blocking Wi‑Fi sign‑in"))
    }

    @Test func tailscaleWithoutExitNodeKeepsTheOriginalDiagnosis() {
        var down = Sample.providerDown.diagnosis
        down.facts.route = Route(addresses: wifiAddresses + tailscale, internetSource: "192.168.1.23")
        #expect(down.verdict == .providerDown)
        #expect(down.report(platform: .iOS).contains("Verdict: Your router is fine. The internet past it isn't."))
        var login = facts(captive: [.portal(portal)], websites: 1)
        login.route = down.facts.route
        #expect(Verdict(facts: login, quality: nil) == .signInNeeded(portal: portal))
    }

    @Test func exitNodeKeepsTheRedirectEvenWhenSomeWebsitesLoad() {
        var login = facts(captive: [.portal(portal)], websites: 1)
        login.route = Route(addresses: wifiAddresses + tailscale, internetSource: "100.101.102.103")
        let verdict = Verdict(facts: login, quality: nil)
        #expect(verdict == .vpnMayBlockSignIn(portal: portal))
        #expect(Advice(verdict: verdict, platform: .macOS, route: login.route).primary?.action == .openSignIn(portal))
    }

    @Test func noWebsitesLoadThroughTheVPN() {
        var silent = Sample.providerDown.diagnosis.facts
        silent.router = .silent
        for var failed in [silent, Sample.names.diagnosis.facts, facts(websites: 0)] {
            failed.route = .vpn
            #expect(Verdict(facts: failed, quality: nil) == .vpnMayBlockSignIn(portal: nil))
        }
        #expect(Sample.vpnSignIn.diagnosis.verdict == .vpnMayBlockSignIn(portal: nil))
    }

    @Test func vpnWithoutWiFiDoesNotSuggestWiFiSignIn() {
        var down = Sample.vpnSignIn.diagnosis.facts
        for link in [Link.cellular, .wired, .other] {
            down.link = link
            #expect(Verdict(facts: down, quality: nil) == .providerDown)
        }
        down.link = .none
        #expect(Verdict(facts: down, quality: nil) == .offline)
    }

    @Test func vpnWithWebAccessKeepsTheOriginalDiagnosis() {
        let slow = Sample.vpn.diagnosis
        #expect(slow.verdict == .slow)
        #expect(Verdict(facts: slow.facts, quality: nil) == .working)
        var partial = facts(names: 1, websites: 1)
        partial.route = .vpn
        #expect(Verdict(facts: partial, quality: nil) == .namesNotResolving)
    }

    @Test func ipsecVPNCarriesInternetTraffic() {
        let ikev2 = [InterfaceAddress(interface: "ipsec0", address: "10.8.0.6")]
        #expect(Route(addresses: wifiAddresses + ikev2, internetSource: "10.8.0.6") == .vpn)
    }

    @Test func noRouteToTheInternetSaysNothingAboutTheVPN() {
        #expect(Route(addresses: wifiAddresses + tailscale, internetSource: nil) == .direct)
    }

    @Test func carrierCallingTunnelsAreNotAVPN() {
        let calling = ["ipsec0", "ipsec1"].map { InterfaceAddress(interface: $0, address: "240b:c010:801:f367:2a:e82c:5051:4c2c") }
        let device = InterfaceAddress(interface: "utun5", address: "fd8d:2b1c:9e4a::1")
        #expect(Route(addresses: wifiAddresses + calling + [device], internetSource: "192.168.1.23") == .direct)
    }

    @Test func slowThroughAVPNSaysToTurnItOffFirst() {
        let wifi = Advice(verdict: .slow, platform: .iOS, route: .vpn)
        let mobile = Advice(verdict: .slow, platform: .iOS, onMobileData: true, route: .vpn)
        #expect(wifi.fixes.first?.title == "Turn off the VPN or exit node")
        #expect(mobile.fixes.first?.title == "Turn off the VPN or exit node")
    }

    @Test func slowWithoutAVPNDoesNotMentionIt() {
        for route in [Route.direct, .vpnBypassed] {
            #expect(!Advice(verdict: .slow, platform: .iOS, route: route).fixes.contains { $0.title.contains("VPN") })
        }
    }

    @Test func reportSaysWhereTrafficLeaves() {
        let report = Sample.vpn.diagnosis.report(platform: .iOS)
        #expect(report.contains("Route: through a VPN"))
        #expect(report.contains("Provider: Honest Networks, LLC (AS29852), New York City"))
    }

    @Test func providerReadsCityFromCloudflareMeta() {
        let body = #"{"asn":29852,"asOrganization":"Honest Networks, LLC","city":"New York City","country":"US"}"#
        #expect(Provider(cloudflareMeta: Data(body.utf8))?.city == "New York City")
    }
}
