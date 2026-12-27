import DatalineCore
import Foundation
import Testing
@testable import DatalineSharing

private let errorPath = "/v1/native-errors"

private func damage(_ directory: URL) throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let file = directory.appending(path: UUID().uuidString.lowercased() + ".json")
    try Data("{".utf8).write(to: file)
}

@MainActor
@Suite struct NativeErrorTests {
    @Test func aCorruptReportAfterShareIsRemovedAndReportedOnceOnRestart() async throws {
        let rig = LinkRig()
        try await rig.sharing().link(code, openAtLogin: false)
        #expect(rig.paths == ["POST /v1/link", "POST /v1/checkin"])
        try damage(rig.directory)
        try damage(rig.directory)
        let relaunched = rig.sharing()
        await relaunched.start()
        #expect(relaunched.state == .on(sharingWith: "Sam"))
        #expect(files(in: rig.directory).isEmpty)
        #expect(await waitUntil { rig.server.requests.contains { $0.path == errorPath } })
        let reports = rig.server.requests.filter { $0.path == errorPath }
        #expect(reports.count == 1)
        let report = try #require(reports.first)
        #expect(report.method == "POST")
        #expect(report.authorization == "Bearer new-token")
        #expect(try JSONDecoder().decode([String: String].self, from: report.body) == [
            "code": "outbox_decode", "platform": "macos", "build": "0.2.2",
        ])
    }

    @Test func readAndWriteFailuresStaySeparateAndSavingStillThrows() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing(build: "217")
        try await sharing.link(code, openAtLogin: false)
        try Data().write(to: rig.directory)
        await sharing.sendWhatIsDue()
        await #expect(throws: CocoaError.self) { try await rig.record(in: sharing) }
        await #expect(throws: CocoaError.self) { try await rig.record(in: sharing) }
        #expect(await waitUntil { rig.server.requests.count { $0.path == errorPath } == 2 })
        let errors = try rig.server.requests.filter { $0.path == errorPath }.map {
            try JSONDecoder().decode([String: String].self, from: $0.body)
        }
        #expect(errors.compactMap { $0["code"] }.sorted() == ["outbox_read", "outbox_write"])
        #expect(errors.allSatisfy { $0["build"] == "217" })
        #expect(sharing.state.isOn)
    }

    @Test func anUnreadableReportIsRemovedEvenWhenErrorDeliveryFails() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { _ in .init(status: 503) }
        let path = rig.directory.appending(path: UUID().uuidString.lowercased() + ".json")
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
        await sharing.sendWhatIsDue()
        #expect(files(in: rig.directory).isEmpty)
        #expect(await waitUntil { rig.server.requests.contains { $0.path == errorPath } })
        let report = try #require(rig.server.requests.last)
        #expect(try JSONDecoder().decode([String: String].self, from: report.body)["code"] == "outbox_read")
        await sharing.sendWhatIsDue()
        #expect(rig.paths == ["POST /v1/link", "POST /v1/checkin", "POST /v1/native-errors"])
    }

    @Test func anOlderLinkStillSharesButOnlyRelinkingEnablesErrors() async throws {
        let rig = LinkRig()
        try await rig.sharing(build: nil).link(code, openAtLogin: false)
        try damage(rig.directory)
        let sharing = rig.sharing()
        await sharing.start()
        await sharing.setSharing(false)
        await sharing.setSharing(true)
        try damage(rig.directory)
        try await rig.record(in: sharing)
        await sharing.sendWhatIsDue()
        #expect(rig.paths == ["POST /v1/link", "POST /v1/checkin", "PUT /v1/calls"])
        rig.server.answer { request in
            request.path == "/v1/link" ? .init(status: 200, body: #"{"token":"replacement","sharingWith":"Sam"}"#) : serverAnswers(request)
        }
        try await sharing.link(code, openAtLogin: false)
        try damage(rig.directory)
        await sharing.sendWhatIsDue()
        #expect(await waitUntil { rig.server.requests.contains { $0.path == errorPath && $0.authorization == "Bearer replacement" } })
    }

    @Test(arguments: ["unlinked", "paused", "removed", "refused", "missing", "locked", "replaced", "failed", "unsaved", "bad build"])
    func noErrorWithoutTheActiveConsentingLink(_ condition: String) async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        if condition != "unlinked" { try await sharing.link(code, openAtLogin: false) }
        switch condition {
        case "paused": await sharing.setSharing(false)
        case "removed": await sharing.remove()
        case "refused":
            rig.server.answer { _ in .init(status: 401) }
            rig.clock.now += 25 * 3600
            await sharing.checkInIfDue()
        case "missing": rig.tokens.delete()
        case "locked": rig.tokens.lockKeychain(true)
        case "replaced": try rig.tokens.write("replacement")
        case "failed":
            rig.server.answer { _ in .init(status: 404) }
            await #expect(throws: Sharing.LinkProblem.linkDoesNotWork) { try await sharing.link(code, openAtLogin: false) }
        case "unsaved":
            rig.tokens.failWrite = true
            await #expect(throws: Sharing.LinkProblem.couldNotSave) { try await sharing.link(code, openAtLogin: false) }
        default: break
        }
        try damage(rig.directory)
        let restarted = rig.sharing(build: condition == "bad build" ? "debug" : "217")
        await restarted.start()
        await restarted.sendWhatIsDue()
        try await Task.sleep(for: .milliseconds(100))
        #expect(!rig.paths.contains("POST /v1/native-errors"))
    }

    @Test func missingFilesAndNetworkFailuresAreNotStorageErrors() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        await sharing.sendWhatIsDue()
        rig.server.answer { _ in .init(status: 503) }
        try await rig.record(in: sharing)
        await sharing.sendWhatIsDue()
        #expect(files(in: rig.directory).count == 1)
        #expect(rig.paths == ["POST /v1/link", "POST /v1/checkin", "PUT /v1/calls"])
    }

    @Test(arguments: ["pause", "remove", "relink"])
    func changingSharingCancelsTheRequest(_ change: String) async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { $0.path == errorPath ? .init(status: 204, waitForDisconnect: true) : serverAnswers($0) }
        try damage(rig.directory)
        await sharing.sendWhatIsDue()
        #expect(await waitUntil { rig.server.requests.contains { $0.path == errorPath } })
        let start = ContinuousClock.now
        switch change {
        case "pause": await sharing.setSharing(false)
        case "remove": await sharing.remove()
        default: try await sharing.link(code, openAtLogin: false)
        }
        #expect(await waitUntil { rig.server.sawDisconnect })
        #expect(ContinuousClock.now - start < .seconds(2))
    }

    @Test func aRedirectNeverReceivesTheTokenOrError() async throws {
        let rig = LinkRig()
        let other = LocalServer()
        defer { other.stop() }
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { _ in .init(status: 307, headers: ["Location: \(other.url.absoluteString)"]) }
        try damage(rig.directory)
        await sharing.sendWhatIsDue()
        #expect(await waitUntil { rig.server.requests.contains { $0.path == errorPath } })
        try await Task.sleep(for: .milliseconds(100))
        #expect(other.requests.isEmpty)
    }

    @Test func theTokenMustStillMatchAtDispatch() async throws {
        let rig = LinkRig()
        try rig.tokens.write("first")
        let errors = NativeErrors(server: rig.server.url, build: "123", defaults: rig.defaults, tokens: rig.tokens)
        errors.consent(to: "first")
        errors.record(.read)
        try rig.tokens.write("second")
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.server.requests.isEmpty)
    }

    @Test func aRefusedDiagnosticRevokesOnlyConsentAndIsNeverRetried() async throws {
        let rig = LinkRig()
        let sharing = rig.sharing()
        try await sharing.link(code, openAtLogin: false)
        rig.server.answer { $0.path == errorPath ? .init(status: 401) : serverAnswers($0) }
        try damage(rig.directory)
        await sharing.sendWhatIsDue()
        #expect(await waitUntil { rig.server.requests.contains { $0.path == errorPath } })
        try await Task.sleep(for: .milliseconds(100))
        try damage(rig.directory)
        let restarted = rig.sharing()
        await restarted.start()
        try await rig.record(in: restarted)
        await restarted.sendWhatIsDue()
        #expect(rig.paths == ["POST /v1/link", "POST /v1/checkin", "POST /v1/native-errors", "PUT /v1/calls"])
    }
}
