import DatalineCore
import Foundation
import Testing
@testable import DatalineSharing

@MainActor
@Suite struct SharingTests {
    @Test func anUnlinkedLaunchMakesNoRequestAndWritesNothing() async {
        let rig = LinkRig()
        let sharing = rig.sharing()
        await sharing.start()
        await sharing.sendWhatIsDue()
        #expect(sharing.state == .notLinked)
        #expect(await sharing.outbox.begin() == nil)
        #expect(rig.server.requests.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: rig.directory.path(percentEncoded: false)))
        #expect(rig.defaults.data(forKey: Sharing.Keys.state) == nil)
    }

    @Test func linkingKeepsTheTokenChecksInAndTurnsOnOpenAtLogin() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: true)
        #expect(sharing.state == .on(sharingWith: "Sam"))
        #expect(rig.tokens.read() == .token("new-token"))
        #expect(rig.loginItem.isOn)
        #expect(rig.paths == ["POST /v1/link", "POST /v1/checkin"])
        #expect(String(decoding: rig.server.requests[0].body, as: UTF8.self) == #"{"code":"Ab3-_Ab3-_Ab3-_Ab3-_22"}"#)
        #expect(rig.server.requests[0].authorization == nil)
        #expect(rig.sharing().state == .on(sharingWith: "Sam"))
    }

    @Test func aUsedLinkChangesNothing() async {
        let rig = LinkRig()
        rig.server.answer { _ in .init(status: 404) }
        let sharing = rig.sharing()
        await #expect(throws: Sharing.LinkProblem.linkDoesNotWork) { try await sharing.link(code, openAtLogin: true) }
        #expect(sharing.state == .notLinked)
        #expect(rig.tokens.read() == .missing)
        #expect(!rig.loginItem.isOn)
    }

    @Test func anUnreachableServerCanBeTriedAgain() async throws {
        let rig = LinkRig(server: LocalServer(listening: false))
        let sharing = rig.sharing()
        await #expect(throws: Sharing.LinkProblem.unreachable) { try await sharing.link(code, openAtLogin: false) }
        rig.server.start()
        try await sharing.link(code, openAtLogin: false)
        #expect(sharing.state == .on(sharingWith: "Sam"))
        #expect(!rig.loginItem.isOn)
    }

    @Test func launchingGetsReadyToRecordWithoutWaitingForTheServer() async throws {
        let rig = LinkRig()
        try await rig.sharing().link(code, openAtLogin: false)
        let before = rig.paths.count
        rig.server.answer { _ in .init(status: 204, delay: 3) }
        rig.clock.now += 48 * 3600
        let relaunched = rig.sharing()
        await relaunched.start()
        #expect(rig.paths.count == before)
        #expect(await relaunched.outbox.begin() != nil)
    }

    @Test func checkInIsOnceADay() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.clock.now += 23 * 3600
        await sharing.sendWhatIsDue()
        #expect(rig.paths.filter { $0 == "POST /v1/checkin" }.count == 1)
        rig.clock.now += 2 * 3600
        await sharing.sendWhatIsDue()
        #expect(rig.paths.filter { $0 == "POST /v1/checkin" }.count == 2)
    }

    @Test func switchedOffSendsNothingAndSwitchingOnNeedsNoLink() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: true)
        rig.server.stop()
        try await rig.record(in: sharing)
        await sharing.sendWhatIsDue()
        await sharing.setSharing(false)
        #expect(sharing.state == .paused(sharingWith: "Sam"))
        #expect(files(in: rig.directory).isEmpty)
        #expect(await sharing.outbox.begin() == nil)
        rig.server.start()
        rig.clock.now += 48 * 3600
        let before = rig.paths.count
        await sharing.sendWhatIsDue()
        await rig.sharing().start()
        #expect(rig.paths.count == before)
        await sharing.setSharing(true)
        #expect(sharing.state == .on(sharingWith: "Sam"))
        await sharing.sendWhatIsDue()
        #expect(rig.paths.count == before + 1)
        #expect(rig.paths.last == "POST /v1/checkin")
        #expect(rig.loginItem.isOn)
    }

    @Test(arguments: ["off", "remove", "relink"])
    func aCheckInInProgressIsCancelled(by change: String) async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { request in request.path == "/v1/checkin" ? .init(status: 204, delay: 4) : serverAnswers(request) }
        rig.clock.now += 48 * 3600
        let before = rig.paths.count { $0 == "POST /v1/checkin" }
        let lastCheckIn = rig.defaults.object(forKey: Sharing.Keys.lastCheckIn) as? Date
        let checkingIn = Task { await sharing.checkInIfDue() }
        #expect(await waitUntil { rig.server.requests.count { $0.path == "/v1/checkin" } == before + 1 })
        let started = ContinuousClock.now
        switch change {
        case "off": await sharing.setSharing(false)
        case "remove": await sharing.remove()
        default:
            rig.server.answer(serverAnswers)
            try await sharing.link(code, openAtLogin: false)
        }
        await checkingIn.value
        #expect(ContinuousClock.now - started < .seconds(2))
        let recorded = rig.defaults.object(forKey: Sharing.Keys.lastCheckIn) as? Date
        #expect(recorded == ["off": lastCheckIn, "remove": nil, "relink": rig.clock.now][change]!)
    }

    @Test func aRefusedReportEndsSharing() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { _ in .init(status: 401) }
        try await rig.record(in: sharing)
        await sharing.sendWhatIsDue()
        #expect(sharing.state == .refused(sharingWith: "Sam"))
        #expect(rig.tokens.read() == .missing)
        let before = rig.paths.count
        rig.clock.now += 48 * 3600
        await sharing.sendWhatIsDue()
        await rig.sharing().start()
        #expect(rig.paths.count == before)
    }

    @Test func aRefusedCheckInEndsSharing() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { _ in .init(status: 401) }
        rig.clock.now += 25 * 3600
        await sharing.sendWhatIsDue()
        #expect(sharing.state == .refused(sharingWith: "Sam"))
    }

    @Test func aMissingTokenShowsAsALinkThatStoppedWorking() async throws {
        let rig = LinkRig()
        let linked = rig.sharing()
        try await linked.link(code, openAtLogin: false)
        rig.tokens.delete()
        let before = rig.paths.count
        let relaunched = rig.sharing()
        await relaunched.start()
        #expect(relaunched.state == .refused(sharingWith: "Sam"))
        #expect(await relaunched.outbox.begin() == nil)
        #expect(rig.paths.count == before)
    }

    @Test(arguments: ["send", "checkIn", "switchOn", "upload"])
    func aTokenThatDisappearsWhileRunningEndsSharing(path: String) async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        let before = rig.paths.count
        if path == "switchOn" { await sharing.setSharing(false) }
        rig.tokens.delete()
        rig.clock.now += 48 * 3600
        switch path {
        case "send": await sharing.sendWhatIsDue()
        case "checkIn": await sharing.checkInIfDue()
        case "switchOn": await sharing.setSharing(true)
        default:
            try await rig.record(in: sharing)
            await sharing.outbox.flush()
        }
        #expect(sharing.state == .refused(sharingWith: "Sam"))
        #expect(files(in: rig.directory).isEmpty)
        #expect(rig.paths.count == before)
    }

    @Test func aLockedKeychainIsTriedAgain() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.tokens.lockKeychain(true)
        let before = rig.paths.count
        let relaunched = rig.sharing()
        await relaunched.start()
        try await rig.record(in: relaunched)
        rig.clock.now += 48 * 3600
        await relaunched.sendWhatIsDue()
        #expect(relaunched.state == .on(sharingWith: "Sam"))
        #expect(rig.paths.count == before)
        #expect(files(in: rig.directory).count == 1)
        rig.tokens.lockKeychain(false)
        await relaunched.sendWhatIsDue()
        #expect(rig.paths.suffix(2) == ["PUT /v1/calls", "POST /v1/checkin"])
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func removingTheLinkEndsTheDeviceAndTurnsOffOnlyTheLoginItemItTurnedOn() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: true)
        await sharing.remove()
        #expect(sharing.state == .notLinked)
        #expect(rig.tokens.read() == .missing)
        #expect(!rig.loginItem.isOn)
        #expect(rig.server.requests.last?.method == "DELETE")
        #expect(rig.server.requests.last?.authorization == "Bearer new-token")

        rig.loginItem.isOn = true
        try await sharing.link(code, openAtLogin: true)
        await sharing.remove()
        #expect(rig.loginItem.isOn)
    }

    @Test func aSecondLinkDropsTheFirstOnesReportsAndDevice() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.stop()
        try await rig.record(in: sharing)
        rig.tokens.delete()
        try rig.tokens.write("old-token")
        rig.server.start()
        try await sharing.link(code, openAtLogin: false)
        await sharing.sendWhatIsDue()
        #expect(!rig.paths.contains("PUT /v1/calls"))
        #expect(rig.server.requests.contains { $0.method == "DELETE" && $0.authorization == "Bearer old-token" })
        #expect(rig.tokens.read() == .token("new-token"))
    }
}
