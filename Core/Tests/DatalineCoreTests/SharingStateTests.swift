import Foundation
import Testing
@testable import DatalineCore

private let states: [SharingState] = [.notLinked, .on(sharingWith: "Sam"), .paused(sharingWith: "Sam"), .refused(sharingWith: "Sam")]

@Suite struct SharingStateTests {
    @Test(arguments: [
        (SharingState.Event.linked(sharingWith: "Alex"), [SharingState.on(sharingWith: "Alex"), .on(sharingWith: "Alex"), .on(sharingWith: "Alex"), .on(sharingWith: "Alex")]),
        (.switchedOff, [.notLinked, .paused(sharingWith: "Sam"), .paused(sharingWith: "Sam"), .refused(sharingWith: "Sam")]),
        (.switchedOn, [.notLinked, .on(sharingWith: "Sam"), .on(sharingWith: "Sam"), .refused(sharingWith: "Sam")]),
        (.refusedByServer, [.notLinked, .refused(sharingWith: "Sam"), .paused(sharingWith: "Sam"), .refused(sharingWith: "Sam")]),
        (.removed, [.notLinked, .notLinked, .notLinked, .notLinked]),
    ])
    func everyTransition(event: SharingState.Event, expected: [SharingState]) {
        #expect(states.map { $0.after(event) } == expected)
    }

    @Test func onlyOnIsOnAndItSurvivesBeingSaved() throws {
        #expect(states.map(\.isOn) == [false, true, false, false])
        #expect(states.map(\.sharingWith) == [nil, "Sam", "Sam", "Sam"])
        for state in states {
            #expect(try JSONDecoder().decode(SharingState.self, from: JSONEncoder().encode(state)) == state)
        }
    }
}

@Suite struct JoinLinkTests {
    private func code(_ text: String) -> String? { URL(string: text).flatMap(JoinLink.init)?.code }

    @Test func readsTheCode() {
        #expect(code("dataline://link?code=Ab3-_Ab3-_Ab3-_Ab3-_22") == "Ab3-_Ab3-_Ab3-_Ab3-_22")
    }

    @Test(arguments: [
        "dataline://link",
        "dataline://link?code=",
        "dataline://link?code=short",
        "dataline://link?code=has%20spaces%20in%20it%20here",
        "dataline://other?code=Ab3-_Ab3-_Ab3-_Ab3-_22",
        "https://link?code=Ab3-_Ab3-_Ab3-_Ab3-_22",
        "dataline://link?code=../../../../../../etc/passwd",
    ])
    func ignoresAnythingElse(text: String) {
        #expect(code(text) == nil)
    }
}
