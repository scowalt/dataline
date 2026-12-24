import DatalineCore
import Foundation
import Testing
@testable import DatalineSharing

@MainActor
private final class FakeLoginItem: LoginItem {
    var isOn = false
    func turnOn() throws { isOn = true }
    func turnOff() throws { isOn = false }
}

private final class Clock: @unchecked Sendable {
    var now = Date()
}

private let code = JoinLink(URL(string: "dataline://link?code=Ab3-_Ab3-_Ab3-_Ab3-_22")!)!

private let serverAnswers: @Sendable (LocalServer.Request) -> LocalServer.Response = { request in
    request.path == "/v1/link" ? .init(status: 200, body: #"{"token":"new-token","sharingWith":"Sam"}"#) : .init(status: 204)
}

@MainActor
private final class Rig {
    let server: LocalServer
    let directory = temporaryDirectory()
    let tokens = MemoryTokens()
    let loginItem = FakeLoginItem()
    let clock = Clock()
    let defaults = MemoryDefaults()

    init(server: LocalServer = LocalServer()) {
        self.server = server
        server.answer(serverAnswers)
    }

    isolated deinit {
        server.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    func sharing() -> Sharing {
        let clock = clock
        return Sharing(
            client: SharingClient(server: server.url, timeout: 5),
            directory: directory,
            appVersion: "0.1.0",
            defaults: defaults,
            tokens: tokens,
            loginItem: loginItem,
            retryDelays: [],
            now: { clock.now }
        )
    }

    var paths: [String] { server.requests.map { "\($0.method) \($0.path.hasPrefix("/v1/calls/") ? "/v1/calls" : $0.path)" } }

    func record(in sharing: Sharing) async throws {
        let recording = try #require(await sharing.outbox.begin())
        try await sharing.outbox.save(callRecord(), as: recording)
        await sharing.outbox.finish(recording)
    }
}

@MainActor
@Suite struct SharingTests {
    @Test func anUnlinkedLaunchMakesNoRequestAndWritesNothing() async {
        let rig = Rig()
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
        let rig = Rig()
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
        let rig = Rig()
        rig.server.answer { _ in .init(status: 404) }
        let sharing = rig.sharing()
        await #expect(throws: Sharing.LinkProblem.linkDoesNotWork) { try await sharing.link(code, openAtLogin: true) }
        #expect(sharing.state == .notLinked)
        #expect(rig.tokens.read() == .missing)
        #expect(!rig.loginItem.isOn)
    }

    @Test func anUnreachableServerCanBeTriedAgain() async throws {
        let rig = Rig(server: LocalServer(listening: false))
        let sharing = rig.sharing()
        await #expect(throws: Sharing.LinkProblem.unreachable) { try await sharing.link(code, openAtLogin: false) }
        rig.server.start()
        try await sharing.link(code, openAtLogin: false)
        #expect(sharing.state == .on(sharingWith: "Sam"))
        #expect(!rig.loginItem.isOn)
    }

    @Test func launchingGetsReadyToRecordWithoutWaitingForTheServer() async throws {
        let rig = Rig()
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
        let rig = Rig()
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
        let rig = Rig()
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

    @Test func aRefusedReportEndsSharing() async throws {
        let rig = Rig()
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
        let rig = Rig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { _ in .init(status: 401) }
        rig.clock.now += 25 * 3600
        await sharing.sendWhatIsDue()
        #expect(sharing.state == .refused(sharingWith: "Sam"))
    }

    @Test func aMissingTokenShowsAsALinkThatStoppedWorking() async throws {
        let rig = Rig()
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
        let rig = Rig()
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
        let rig = Rig()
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
        let rig = Rig()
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
        let rig = Rig()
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
