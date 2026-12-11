import Testing
@testable import DatalineCore

@Suite struct FreshNamesTests {
    @Test func everyCheckAsksOneNewNamePerZone() {
        let first = FreshNames.make()
        let second = FreshNames.make()
        #expect(zip(first, FreshNames.wildcardZones).allSatisfy { $0.hasSuffix(".\($1)") })
        #expect(Set(first + second).count == 6)
    }

    @Test func labelsAreValidHostnameLabels() {
        let labels = FreshNames.make().map { String($0.prefix { $0 != "." }) }
        #expect(labels.allSatisfy { $0.count == 18 && $0.allSatisfy { $0.isLetter || $0.isNumber } && $0 == $0.lowercased() })
    }
}
