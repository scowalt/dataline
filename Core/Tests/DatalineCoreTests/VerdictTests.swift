import Foundation
import Testing
@testable import DatalineCore

let portal = URL(string: "http://10.0.0.1/login")!

func facts(
    link: Link = .wifi(name: "Blue Bottle Guest", signalDBm: nil),
    router: RouterReply = .answered(milliseconds: 4),
    captive: [CaptiveResult] = [.open, .open, .open],
    names: Int = 3,
    byAddress: Int = 2,
    websites: Int = 3
) -> Facts {
    Facts(
        link: link,
        gatewayAddress: "192.168.0.1",
        router: router,
        captive: zip(CaptiveEndpoint.allCases, captive).map { CaptiveCheck(endpoint: $0, result: $1) },
        names: Tally(succeeded: names, attempted: 3),
        internetByAddress: Tally(succeeded: byAddress, attempted: 2),
        websites: Tally(succeeded: websites, attempted: 3)
    )
}

@Suite struct VerdictTests {
    @Test func everythingAnsweringIsWorking() {
        #expect(Verdict(facts: facts(), quality: nil) == .working)
    }

    @Test func noLinkIsOffline() {
        #expect(Verdict(facts: facts(link: .none, router: .noGateway, captive: [.unreachable, .unreachable, .unreachable], names: 0, byAddress: 0, websites: 0), quality: nil) == .offline)
    }

    @Test func twoPortalVotesNeedSignInAndKeepTheRedirect() {
        let verdict = Verdict(facts: facts(captive: [.portal(nil), .portal(portal), .open], websites: 0), quality: nil)
        #expect(verdict == .signInNeeded(portal: portal))
    }

    @Test func onePortalVoteIsNotEnough() {
        #expect(Verdict(facts: facts(captive: [.portal(portal), .open, .open]), quality: nil) == .working)
    }

    @Test func portalWinsEvenWhenSomeWebsitesLoad() {
        #expect(Verdict(facts: facts(captive: [.portal(portal), .portal(portal), .portal(portal)], websites: 1), quality: nil) == .signInNeeded(portal: portal))
    }

    @Test func portalVotesAreIgnoredWhenEveryWebsiteLoads() {
        #expect(Verdict(facts: facts(captive: [.portal(nil), .portal(nil), .open]), quality: nil) == .working)
    }

    @Test func oneRedirectWhileEverythingElseFailsNeedsSignIn() {
        let partial = facts(captive: [.open, .portal(portal), .unreachable], names: 3, byAddress: 0, websites: 0)
        #expect(Verdict(facts: partial, quality: nil) == .signInNeeded(portal: portal))
    }

    @Test func silentRouterThatForwardsLookupsIsNotBlamed() {
        let down = facts(router: .silent, captive: [.unreachable, .unreachable, .unreachable], names: 2, byAddress: 0, websites: 0)
        #expect(Verdict(facts: down, quality: nil) == .providerDown)
    }

    @Test func noRouterAddressIsNotBlamedOnTheRouter() {
        let down = facts(link: .cellular, router: .noGateway, captive: [.unreachable, .unreachable, .unreachable], names: 0, byAddress: 0, websites: 0)
        #expect(Verdict(facts: down, quality: nil) == .providerDown)
        #expect(Advice(verdict: .providerDown, platform: .iOS, onMobileData: true).headline == "Mobile data isn't reaching the internet")
    }

    @Test func routerAnswersButNothingPastItIsProviderDown() {
        let down = facts(captive: [.unreachable, .unreachable, .unreachable], names: 0, byAddress: 0, websites: 0)
        #expect(Verdict(facts: down, quality: nil) == .providerDown)
    }

    @Test func silentRouterAndNoInternetIsRouterSilent() {
        let down = facts(router: .silent, captive: [.unreachable, .unreachable, .unreachable], names: 0, byAddress: 0, websites: 0)
        #expect(Verdict(facts: down, quality: nil) == .routerSilent)
    }

    @Test func silentRouterIsFineWhenWebsitesLoad() {
        #expect(Verdict(facts: facts(router: .silent), quality: nil) == .working)
    }

    @Test func addressesWorkButNamesDontIsDNS() {
        #expect(Verdict(facts: facts(captive: [.unreachable, .unreachable, .unreachable], names: 0, websites: 0), quality: nil) == .namesNotResolving)
    }

    @Test func mostNamesFailingIsDNSEvenWhenCachedWebsitesLoad() {
        let passpoint = facts(link: .wifi(name: "Passpoint Secure", signalDBm: nil), captive: [.open, .open, .open, .open, .open], names: 1)
        #expect(Verdict(facts: passpoint, quality: nil) == .namesNotResolving)
    }

    @Test func oneSlowLookupIsStillWorking() {
        #expect(Verdict(facts: facts(names: 2), quality: nil) == .working)
    }

    @Test func mostNamesFailingWhileWebsitesFailIsDNS() {
        #expect(Verdict(facts: facts(names: 1, websites: 0), quality: nil) == .namesNotResolving)
    }

    @Test func namesAndAddressesWorkButWebsitesDontIsBlocked() {
        #expect(Verdict(facts: facts(websites: 0), quality: nil) == .websitesBlocked)
        #expect(Verdict(facts: facts(names: 2, websites: 0), quality: nil) == .websitesBlocked)
    }

    @Test func poorCallQualityIsSlow() {
        let quality = Quality(router: nil, internet: LatencyStats(medianMs: 420, jitterMs: 10, lossPercent: 0))
        #expect(Verdict(facts: facts(), quality: quality) == .slow)
    }

    @Test func hopsBeforeTheBreakAreOkAndAfterAreUnchecked() {
        let verdict = Verdict.signInNeeded(portal: nil)
        #expect(Hop.allCases.map(verdict.state(of:)) == [.ok, .ok, .broken, .unchecked])
        #expect(Hop.allCases.map(Verdict.working.state(of:)) == [.ok, .ok, .ok, .ok])
    }

    @Test func mobileDataShowsOnlyDeviceAndInternetWhenNoSignIn() {
        let mobile = facts(link: .cellular, router: .noGateway)
        #expect(Verdict.working.hops(for: mobile) == [.device, .internet])
        #expect(Verdict.providerDown.hops(for: mobile) == [.device, .internet])
        #expect(Verdict.signInNeeded(portal: portal).hops(for: mobile) == [.device, .signIn, .internet])
    }

    @Test func wifiShowsRouterAndOnlyShowsSignInWhenPortalDetected() {
        let wifi = facts()
        #expect(Verdict.working.hops(for: wifi) == [.device, .router, .internet])
        #expect(Verdict.routerSilent.hops(for: wifi) == [.device, .router, .internet])
        #expect(Verdict.signInNeeded(portal: portal).hops(for: wifi) == [.device, .router, .signIn, .internet])
    }

    @Test func offlineShowsDeviceAndInternetOnly() {
        let offline = facts(link: .none, router: .noGateway)
        #expect(Verdict.offline.hops(for: offline) == [.device, .internet])
    }

    @Test func mobileAdviceDoesNotMentionRouter() {
        let slow = Advice(verdict: .slow, platform: .iOS, onMobileData: true)
        #expect(!slow.fixes.contains { $0.title.localizedCaseInsensitiveContains("router") })
        let dns = Advice(verdict: .namesNotResolving, platform: .iOS, onMobileData: true)
        #expect(!dns.fixes.contains { $0.title.localizedCaseInsensitiveContains("router") })
    }

    @Test func signInAdviceLeadsWithTheSignInButton() {
        let advice = Advice(verdict: .signInNeeded(portal: portal), platform: .iOS)
        #expect(advice.primary?.action == .openSignIn(portal))
        #expect(advice.headline == "This Wi‑Fi wants you to sign in")
    }

    @Test func flushDNSIsOfferedOnlyOnMac() {
        let mac = Advice(verdict: .namesNotResolving, platform: .macOS).fixes.compactMap(\.action)
        let phone = Advice(verdict: .namesNotResolving, platform: .iOS).fixes.compactMap(\.action)
        #expect(mac.contains(.copyFlushDNSCommand))
        #expect(!phone.contains(.copyFlushDNSCommand))
    }

    @Test func reportNamesTheVerdictAndThePortal() {
        let diagnosis = Diagnosis(facts: facts(captive: [.portal(portal), .portal(portal), .open], websites: 0), quality: nil, checkedAt: Date(timeIntervalSince1970: 0))
        let report = diagnosis.report(platform: .macOS)
        #expect(report.contains("Verdict: This Wi‑Fi wants you to sign in"))
        #expect(report.contains("Apple sign‑in page at http://10.0.0.1/login"))
    }
}

@Suite struct CaptiveEndpointTests {
    @Test func appleSuccessPageIsOpen() {
        let body = Data("<HTML><HEAD><TITLE>Success</TITLE></HEAD><BODY>Success</BODY></HTML>".utf8)
        #expect(CaptiveEndpoint.apple.classify(status: 200, location: nil, body: body) == .open)
    }

    @Test func redirectIsAPortalWithAnAbsoluteURL() {
        #expect(CaptiveEndpoint.google.classify(status: 302, location: "/login?x=1", body: Data()) == .portal(URL(string: "http://connectivitycheck.gstatic.com/login?x=1")!))
    }

    @Test func redirectToANonWebSchemeKeepsNoURL() {
        #expect(CaptiveEndpoint.apple.classify(status: 302, location: "javascript:alert(1)", body: Data()) == .portal(nil))
        #expect(CaptiveEndpoint.apple.classify(status: 302, location: "tel:5551234", body: Data()) == .portal(nil))
    }

    @Test func errorStatusIsUnreachableNotAPortal() {
        #expect(CaptiveEndpoint.apple.classify(status: 403, location: nil, body: Data("Blocked".utf8)) == .unreachable)
        #expect(CaptiveEndpoint.google.classify(status: 503, location: nil, body: Data()) == .unreachable)
    }

    @Test func replacedContentIsAPortal() {
        #expect(CaptiveEndpoint.google.classify(status: 200, location: nil, body: Data("<html>Welcome</html>".utf8)) == .portal(nil))
        #expect(CaptiveEndpoint.microsoft.classify(status: 200, location: nil, body: Data("Microsoft Connect Test".utf8)) == .open)
    }

    @Test func firefoxAndUbuntuAnswersAreOpen() {
        #expect(CaptiveEndpoint.firefox.classify(status: 200, location: nil, body: Data("success\n".utf8)) == .open)
        #expect(CaptiveEndpoint.ubuntu.classify(status: 204, location: nil, body: Data()) == .open)
        #expect(CaptiveEndpoint.ubuntu.classify(status: 200, location: nil, body: Data("<html>Sign in</html>".utf8)) == .portal(nil))
    }

    static let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    @Test func iPhoneAppAllowsPlainWebToEveryCheck() throws {
        let data = try Data(contentsOf: Self.repository.appending(path: "Support/Dataline-Info.plist"))
        let plist = try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let domains = try #require((plist["NSAppTransportSecurity"] as? [String: Any])?["NSExceptionDomains"] as? [String: [String: Bool]])
        for endpoint in CaptiveEndpoint.allCases {
            #expect(domains[endpoint.url.host() ?? ""]?["NSExceptionAllowsInsecureHTTPLoads"] == true, "\(endpoint.label)")
        }
    }

    @Test func macAppAllowsPlainWebToEveryCheck() throws {
        let project = try String(contentsOf: Self.repository.appending(path: "Mac/project.yml"), encoding: .utf8)
        let lines = project.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        let allowed = Set(zip(lines, lines.dropFirst()).filter { $0.1 == "NSExceptionAllowsInsecureHTTPLoads: true" }.map { String($0.0.dropLast()) })
        for endpoint in CaptiveEndpoint.allCases {
            #expect(allowed.contains(endpoint.url.host() ?? ""), "\(endpoint.label)")
        }
    }
}

@Suite struct LatencyStatsTests {
    @Test func medianJitterAndLoss() throws {
        let stats = try #require(LatencyStats(samples: [10, 20, nil, 30, 10]))
        #expect(stats.medianMs == 15)
        #expect(stats.jitterMs == 40.0 / 3)
        #expect(stats.lossPercent == 20)
    }

    @Test func allLostHasNoStats() {
        #expect(LatencyStats(samples: [nil, nil]) == nil)
    }

    @Test func gradeBands() {
        #expect(CallGrade(LatencyStats(medianMs: 20, jitterMs: 3, lossPercent: 0)) == .good)
        #expect(CallGrade(LatencyStats(medianMs: 200, jitterMs: 3, lossPercent: 0)) == .fair)
        #expect(CallGrade(LatencyStats(medianMs: 20, jitterMs: 3, lossPercent: 10)) == .poor)
    }

    @Test func megabitsPerSecond() {
        #expect(SpeedResult.mbps(bytes: 12_500_000, seconds: 1) == 100)
    }
}
