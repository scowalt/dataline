import Foundation
import Testing
@testable import DatalineCore

@Test func readsProviderFromCloudflareMeta() {
    let body = #"{"hostname":"speed.cloudflare.com","clientIp":"216.132.33.60","asn":29852,"asOrganization":"Honest Networks, LLC","country":"US"}"#
    #expect(Provider(cloudflareMeta: Data(body.utf8)) == Provider(name: "Honest Networks, LLC", asn: 29852))
}

@Test func noProviderFromEmptyMeta() {
    #expect(Provider(cloudflareMeta: Data("{}".utf8)) == nil)
    #expect(Provider(cloudflareMeta: Data("<html>".utf8)) == nil)
}

@Test func peeringDBGivesShortNameAndLogo() {
    var provider = Provider(name: "Honest Networks, LLC", asn: 29852)
    #expect(provider.peeringDBURL?.absoluteString == "https://www.peeringdb.com/api/net?asn=29852&fields=name,website")
    provider.addPeeringDB(Data(#"{"data": [{"name": "Honest Networks", "website": "https://honest.net"}], "meta": {}}"#.utf8))
    #expect(provider.label == "Honest Networks")
    #expect(provider.logoURL?.absoluteString == "https://www.google.com/s2/favicons?domain=honest.net&sz=128")
}

@Test func labelDropsCompanySuffixWithoutPeeringDB() {
    var provider = Provider(name: "Honest Networks, LLC", asn: 29852)
    provider.addPeeringDB(Data(#"{"data": [], "meta": {}}"#.utf8))
    #expect(provider.label == "Honest Networks")
    #expect(provider.logoURL == nil)
}

@Test func reportNamesProvider() {
    let report = Sample.working.diagnosis.report(platform: .iOS)
    #expect(report.contains("Provider: Comcast Cable Communications, LLC (AS7922)"))
}
