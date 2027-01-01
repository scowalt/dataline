import DatalineCore
import Foundation
import Testing
@testable import DatalineSharing

private struct Rig {
    var server: LocalServer
    var directory = temporaryDirectory()
    var tokens = MemoryTokens("secret-token")
    var events = Events()

    func outbox(retryDelays: [Duration] = [], now: @escaping @Sendable () -> Date = { Date() }) async -> ReportOutbox {
        let tokens = tokens
        let events = events
        let outbox = ReportOutbox(
            directory: directory,
            client: SharingClient(server: server.url, timeout: 5),
            appVersion: "0.1.0",
            retryDelays: retryDelays,
            now: now,
            token: { tokens.read() },
            notify: { await events.add($0) }
        )
        await outbox.open()
        return outbox
    }

    @discardableResult
    func record(_ record: CallRecord, in outbox: ReportOutbox) async throws -> ReportOutbox.Recording {
        let recording = try #require(await outbox.begin())
        try await outbox.save(record, as: recording)
        await outbox.finish(recording)
        return recording
    }
}

private func endedAt(_ request: LocalServer.Request) throws -> String? {
    try #require(JSONSerialization.jsonObject(with: request.body) as? [String: Any])["endedAt"] as? String
}

@Suite struct ReportOutboxTests {
    @Test func anAcceptedReportIsSentOnceAndDeleted() async throws {
        let rig = Rig(server: LocalServer())
        let outbox = await rig.outbox()
        let recording = try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        await outbox.flush()
        let request = try #require(rig.server.requests.first)
        #expect(rig.server.requests.count == 1)
        #expect(request.method == "PUT")
        #expect(request.path == "/v1/calls/\(recording.id.uuidString.lowercased())")
        #expect(request.authorization == "Bearer secret-token")
        #expect(try endedAt(request) != nil)
        #expect(files(in: rig.directory).isEmpty)
        #expect(await rig.events.all == [.accepted(recording.id)])
    }

    @Test func anOpenCallIsSentAndKept() async throws {
        let rig = Rig(server: LocalServer())
        let outbox = await rig.outbox()
        let recording = try #require(await outbox.begin())
        try await outbox.save(callRecord(finished: false), as: recording)
        await outbox.flush()
        #expect(try endedAt(rig.server.requests[0]) == nil)
        #expect(files(in: rig.directory).count == 1)
        #expect(await rig.events.all.isEmpty)
        try await outbox.save(callRecord(), as: recording)
        await outbox.flush()
        #expect(files(in: rig.directory).isEmpty)
        #expect(await rig.events.all == [.accepted(recording.id)])
    }

    @Test func aRefusedTokenStopsSendingAndDropsTheReports() async throws {
        let rig = Rig(server: LocalServer())
        rig.server.answer { _ in .init(status: 401) }
        let outbox = await rig.outbox(retryDelays: [.milliseconds(10)])
        try await rig.record(callRecord(), in: outbox)
        try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        try await Task.sleep(for: .milliseconds(100))
        await outbox.flush()
        #expect(rig.server.requests.count == 1)
        #expect(files(in: rig.directory).isEmpty)
        #expect(await rig.events.all == [.refused])
        #expect(await outbox.begin() == nil)
    }

    @Test func aServerErrorIsRetriedUntilTheReportIsAccepted() async throws {
        let rig = Rig(server: LocalServer())
        let server = rig.server
        server.answer { [unowned server] _ in .init(status: server.requests.count == 1 ? 500 : 204) }
        let outbox = await rig.outbox(retryDelays: [.milliseconds(20)])
        let recording = try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        #expect(await waitUntil { await rig.events.all == [.accepted(recording.id)] })
        #expect(rig.server.requests.count == 2)
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func aReportWaitsForTheNetworkToComeBack() async throws {
        let rig = Rig(server: LocalServer(listening: false))
        let outbox = await rig.outbox()
        let recording = try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        #expect(files(in: rig.directory).count == 1)
        #expect(await rig.events.all.isEmpty)
        rig.server.start()
        await outbox.flush()
        #expect(rig.server.requests.count == 1)
        #expect(await rig.events.all == [.accepted(recording.id)])
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func anUnsentReportSurvivesARestart() async throws {
        let rig = Rig(server: LocalServer(listening: false))
        let first = await rig.outbox()
        let recording = try await rig.record(callRecord(), in: first)
        await first.flush()
        rig.server.start()
        let second = await rig.outbox()
        await second.recover()
        await second.flush()
        #expect(rig.server.requests.map(\.path) == ["/v1/calls/\(recording.id.uuidString.lowercased())"])
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func aRecordLeftOpenByACrashIsClosedAtItsLastBeatAndSent() async throws {
        let rig = Rig(server: LocalServer())
        let start = Date(timeIntervalSince1970: (Date().timeIntervalSince1970 - 3600).rounded())
        let crashed = await rig.outbox()
        let recording = try #require(await crashed.begin())
        try await crashed.save(callRecord(start: start, finished: false), as: recording)
        let relaunched = await rig.outbox()
        await relaunched.recover()
        await relaunched.flush()
        let body = try #require(JSONSerialization.jsonObject(with: rig.server.requests[0].body) as? [String: Any])
        let lastBeat = start.addingTimeInterval(19).formatted(.iso8601)
        #expect(body["endedAt"] as? String == lastBeat)
        #expect((body["incidents"] as? [[String: Any]])?.first?["endedAt"] as? String == lastBeat)
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func theLiveCallIsNotMistakenForACrash() async throws {
        let rig = Rig(server: LocalServer())
        let outbox = await rig.outbox()
        let recording = try #require(await outbox.begin())
        try await outbox.save(callRecord(finished: false), as: recording)
        await outbox.recover()
        await outbox.flush()
        #expect(try endedAt(rig.server.requests[0]) == nil)
        #expect(files(in: rig.directory).count == 1)
    }

    @Test func switchingSharingOffDropsAWaitingReportForGood() async throws {
        let rig = Rig(server: LocalServer(listening: false))
        let outbox = await rig.outbox(retryDelays: [.milliseconds(10)])
        let recording = try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        await outbox.close()
        rig.server.start()
        await outbox.flush()
        try await outbox.save(callRecord(), as: recording)
        await outbox.open()
        try await outbox.save(callRecord(), as: recording)
        await outbox.flush()
        try await Task.sleep(for: .milliseconds(100))
        #expect(rig.server.requests.isEmpty)
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func switchingSharingOffDuringASendSendsNothingMore() async throws {
        let rig = Rig(server: LocalServer())
        rig.server.answer { _ in .init(status: 204, delay: 0.3) }
        let outbox = await rig.outbox()
        try await rig.record(callRecord(), in: outbox)
        try await rig.record(callRecord(), in: outbox)
        let flush = Task { await outbox.flush() }
        #expect(await waitUntil { rig.server.requests.count == 1 })
        await outbox.close()
        await flush.value
        #expect(rig.server.requests.count == 1)
        #expect(await rig.events.all.isEmpty)
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func aFlushAskedForByACancelledTaskStillSends() async throws {
        let rig = Rig(server: LocalServer())
        let outbox = await rig.outbox()
        try await rig.record(callRecord(), in: outbox)
        await Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await outbox.flush()
        }.value
        #expect(rig.server.requests.count == 1)
        #expect(files(in: rig.directory).isEmpty)
    }

    @Test func aLockedKeychainHoldsTheReportAndRetries() async throws {
        let rig = Rig(server: LocalServer())
        rig.tokens.lockKeychain(true)
        let outbox = await rig.outbox(retryDelays: [.milliseconds(20)])
        let recording = try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        #expect(rig.server.requests.isEmpty)
        #expect(files(in: rig.directory).count == 1)
        rig.tokens.lockKeychain(false)
        #expect(await waitUntil { await rig.events.all == [.accepted(recording.id)] })
    }

    @Test func aReportOlderThanTwoWeeksIsDropped() async throws {
        let rig = Rig(server: LocalServer())
        let outbox = await rig.outbox()
        try await rig.record(callRecord(start: Date().addingTimeInterval(-15 * 86400)), in: outbox)
        try await rig.record(callRecord(start: Date().addingTimeInterval(-13 * 86400)), in: outbox)
        await outbox.flush()
        #expect(rig.server.requests.count == 1)
        #expect(files(in: rig.directory).isEmpty)
        #expect(await rig.events.all.count { if case .expired = $0 { true } else { false } } == 1)
    }

    @Test(arguments: [400, 404, 413])
    func aReportTheServerWillNeverTakeIsNotSentAgain(status: Int) async throws {
        let rig = Rig(server: LocalServer())
        let server = rig.server
        server.answer { [unowned server] _ in .init(status: server.requests.count == 1 ? status : 204) }
        let outbox = await rig.outbox(retryDelays: [.milliseconds(10)])
        let refused = try await rig.record(callRecord(start: Date().addingTimeInterval(-900)), in: outbox)
        let taken = try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        try await Task.sleep(for: .milliseconds(100))
        await outbox.flush()
        #expect(rig.server.requests.count == 2)
        #expect(files(in: rig.directory).isEmpty)
        #expect(await rig.events.all == [.rejected(refused.id, status: status), .accepted(taken.id)])
    }

    @Test func aRefusedOpenCallIsSentAgainOnceItHasEnded() async throws {
        let rig = Rig(server: LocalServer())
        let server = rig.server
        server.answer { [unowned server] _ in .init(status: server.requests.count == 1 ? 400 : 204) }
        let outbox = await rig.outbox()
        let recording = try #require(await outbox.begin())
        try await outbox.save(callRecord(finished: false), as: recording)
        await outbox.flush()
        #expect(await rig.events.all.isEmpty)
        #expect(files(in: rig.directory).count == 1)
        try await outbox.save(callRecord(), as: recording)
        await outbox.flush()
        #expect(await rig.events.all == [.accepted(recording.id)])
    }

    @Test func aRedirectDoesNotCarryTheTokenElsewhere() async throws {
        let other = LocalServer()
        let rig = Rig(server: LocalServer())
        let target = other.url.appending(path: "elsewhere").absoluteString
        rig.server.answer { _ in .init(status: 307, headers: ["Location: \(target)"]) }
        let outbox = await rig.outbox()
        try await rig.record(callRecord(), in: outbox)
        await outbox.flush()
        #expect(other.requests.isEmpty)
        #expect(await !rig.events.all.contains { if case .accepted = $0 { true } else { false } })
        #expect(files(in: rig.directory).count == 1)
    }
}
