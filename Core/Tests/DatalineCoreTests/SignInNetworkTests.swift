import Foundation
import Testing
@testable import DatalineCore

let unitedPortal = URL(string: "http://www.unitedwifi.com/")!
let messagingAndDeviceChecks = ["apple.com", "icloud.com", "google.com", "gstatic.com", "msftconnecttest.com", "whatsapp.net", "facebook.com", "united.com"]

struct SignInNetwork {
    var letsThrough: [String]
    var redirectsTo: URL?

    func answers(_ url: URL) -> Bool {
        let host = url.host() ?? ""
        return letsThrough.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    func result(of endpoint: CaptiveEndpoint) -> CaptiveResult {
        if answers(endpoint.url) { return .open }
        guard let redirectsTo else { return .unreachable }
        return endpoint.classify(status: 302, location: redirectsTo.absoluteString, body: Data())
    }

    var facts: Facts {
        Facts(
            link: .wifi(name: "United_Wi-Fi", signalDBm: nil),
            gatewayAddress: "172.19.0.1",
            router: .answered(milliseconds: 3),
            captive: CaptiveEndpoint.allCases.map { CaptiveCheck(endpoint: $0, result: result(of: $0)) },
            names: Tally(succeeded: 3, attempted: 3),
            internetByAddress: Tally(succeeded: 0, attempted: 2),
            websites: Tally(succeeded: Websites.urls.filter(answers).count, attempted: Websites.urls.count)
        )
    }
}

@Suite struct SignInNetworkTests {
    @Test func networkThatLetsMessagingAppsThroughNeedsSignIn() {
        let united = SignInNetwork(letsThrough: messagingAndDeviceChecks, redirectsTo: unitedPortal)
        #expect(Verdict(facts: united.facts, quality: nil) == .signInNeeded(portal: unitedPortal))
    }

    @Test func networkThatRedirectsPlainWebButLetsBigSitesThroughNeedsSignIn() {
        let network = SignInNetwork(letsThrough: ["www.apple.com", "www.google.com", "www.cloudflare.com"], redirectsTo: unitedPortal)
        #expect(Verdict(facts: network.facts, quality: nil) == .signInNeeded(portal: unitedPortal))
    }

    @Test func networkThatAlsoLetsOneSecureSiteAndOneCheckThroughNeedsSignIn() {
        let network = SignInNetwork(letsThrough: messagingAndDeviceChecks + ["cloudflare.com", "detectportal.firefox.com"], redirectsTo: unitedPortal)
        #expect(Verdict(facts: network.facts, quality: nil) == .signInNeeded(portal: unitedPortal))
    }

    @Test func networkThatSilentlyHoldsOtherSitesOffersTheSignInPage() {
        let network = SignInNetwork(letsThrough: messagingAndDeviceChecks, redirectsTo: nil)
        let verdict = Verdict(facts: network.facts, quality: nil)
        #expect(verdict == .websitesBlocked)
        #expect(Advice(verdict: verdict, platform: .iOS).primary?.action == .openSignIn(nil))
    }
}
