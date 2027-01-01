import DatalineCore
import Foundation
import Testing
@testable import DatalineSharing

private actor FakeRecorder: CallRecorder {
    private var record: CallRecord
    private var last: CallRecord
    private var sinks: (save: @Sendable (CallRecord) async -> Void, changed: @Sendable (CallRecord) async -> Void)?
    private(set) var isDone = false
    private var finishing: CheckedContinuation<Void, Never>?
    var waitingToFinish: Bool { finishing != nil }
    var pauseAtEnd = false

    func delayFinish() { pauseAtEnd = true }

    func finish() {
        finishing?.resume()
        finishing = nil
    }

    init(start: Date) {
        record = callRecord(start: start, finished: false)
        last = callRecord(start: start)
    }

    var isRunning: Bool { sinks != nil && !isDone }

    func run(save: @escaping @Sendable (CallRecord) async -> Void, changed: @escaping @Sendable (CallRecord) async -> Void) async -> CallRecord {
        await save(record)
        await changed(record)
        sinks = (save, changed)
        while !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(5))
        }
        if pauseAtEnd { await withCheckedContinuation { finishing = $0 } }
        await save(last)
        isDone = true
        return last
    }

    func end(by date: Date) {}

    func publishAgain() async {
        await sinks?.save(record)
        await sinks?.changed(record)
    }
}

@MainActor
private final class Call {
    let rig: LinkRig
    let sharing: Sharing
    var session: CallSession!
    private(set) var recorders: [FakeRecorder] = []
    private(set) var starts: [Date] = []
    private var detector: AsyncStream<CallChange>.Continuation?

    init(_ rig: LinkRig) async throws {
        self.rig = rig
        rig.server.answer { [unowned server = rig.server] request in
            guard request.path == "/v1/link" else { return .init(status: 204) }
            let token = "token-\(server.requests.count { $0.path == "/v1/link" })"
            return .init(status: 200, body: #"{"token":"\#(token)","sharingWith":"Sam"}"#)
        }
        sharing = rig.sharing()
        session = CallSession(
            sharing: sharing,
            changes: { [unowned self] in
                let (stream, continuation) = AsyncStream.makeStream(of: CallChange.self)
                detector = continuation
                return stream
            },
            makeRecorder: { [unowned self] _ in
                let start = Date().addingTimeInterval(Double(recorders.count) - 600)
                let recorder = FakeRecorder(start: start)
                recorders.append(recorder)
                starts.append(start)
                return recorder
            }
        )
        try await sharing.link(code, openAtLogin: false)
    }

    func join(again count: Int = 1) async {
        detector?.yield(.started(app: "us.zoom.xos", at: Date()))
        #expect(await waitUntil { await self.isRecording(count) })
    }

    func isRecording(_ count: Int) async -> Bool {
        guard recorders.count == count else { return false }
        return await recorders[count - 1].isRunning
    }

    func leave() async {
        detector?.yield(.ended(app: "us.zoom.xos", at: Date()))
        let last = recorders.last!
        #expect(await waitUntil { await last.isDone })
    }

    var summaryStart: Date? {
        guard case .after(let summary, _) = session.summary else { return nil }
        return summary.start
    }

    var status: ReportStatus? {
        guard case .after(_, let status) = session.summary else { return nil }
        return status
    }

    var waiting: Int { files(in: rig.directory).count }

    var uploads: [LocalServer.Request] { rig.server.requests.filter { $0.method == "PUT" } }
}

@MainActor
@Suite struct CallSessionTests {
    @Test func recordingIncludesTheFinalSaveButNotIdleListening() async throws {
        let call = try await Call(LinkRig())
        #expect(call.session.isWatching)
        #expect(!call.session.isRecording)
        await call.join()
        #expect(call.session.isRecording)
        let recorder = call.recorders[0]
        await recorder.delayFinish()
        async let left: Void = call.leave()
        #expect(await waitUntil { await recorder.waitingToFinish })
        #expect(call.session.isRecording)
        await recorder.finish()
        await left
        #expect(await waitUntil { await !call.session.isRecording })
    }

    @Test func linkingDuringACallMovesTheRecordingToTheNewLink() async throws {
        let call = try await Call(LinkRig())
        await call.join()
        #expect(call.session.drop != nil)
        try await call.sharing.link(code, openAtLogin: false)
        #expect(await waitUntil { await call.isRecording(2) })
        #expect(await call.recorders[0].isDone)
        await call.recorders[0].publishAgain()
        await call.leave()
        #expect(await waitUntil { await call.status == .sent })
        #expect(call.summaryStart.map { abs($0.timeIntervalSince(call.starts[1])) < 1 } == true)
        #expect(call.waiting == 0)
        #expect(Set(call.uploads.map(\.authorization)) == ["Bearer token-2"])
        #expect(Set(call.uploads.map(\.path)).count == 1)
    }

    @Test func aReportIsSaidToBeWaitingOnlyWhileItsFileWaits() async throws {
        let call = try await Call(LinkRig())
        await call.join()
        call.rig.server.stop()
        await call.leave()
        #expect(await waitUntil { await call.status == .waiting })
        #expect(call.waiting == 1)
        call.rig.server.start()
        await call.sharing.sendWhatIsDue()
        #expect(await waitUntil { await call.status == .sent })
        #expect(call.waiting == 0)
    }

    @Test func aNewLinkForgetsTheSummaryOfTheOldOne() async throws {
        let call = try await Call(LinkRig())
        await call.join()
        call.rig.server.stop()
        await call.leave()
        #expect(await waitUntil { await call.status == .waiting })
        call.rig.server.start()
        try await call.sharing.link(code, openAtLogin: false)
        #expect(call.session.summary == nil)
        #expect(call.waiting == 0)
    }

    @Test func aReportThatCouldNotBeSavedIsNotSaidToBeWaiting() async throws {
        let call = try await Call(LinkRig())
        try Data().write(to: URL.temporaryDirectory.appending(path: call.rig.directory.lastPathComponent, directoryHint: .notDirectory))
        call.rig.server.stop()
        await call.join()
        await call.leave()
        #expect(await waitUntil { await call.status == .rejected })
    }

    @Test func aReportThatExpiredIsNotSaidToBeWaiting() async throws {
        let call = try await Call(LinkRig())
        await call.join()
        call.rig.server.stop()
        await call.leave()
        #expect(await waitUntil { await call.status == .waiting })
        call.rig.clock.now += 15 * 86400
        await call.sharing.sendWhatIsDue()
        #expect(await waitUntil { await call.status == .rejected })
        #expect(call.waiting == 0)
    }

    @Test func switchingOffEndsTheRecordingAndSaysAWaitingReportWasNotSent() async throws {
        let call = try await Call(LinkRig())
        await call.join()
        await call.sharing.setSharing(false)
        #expect(await waitUntil { await call.recorders[0].isDone })
        #expect(call.session.drop == nil)
        #expect(!call.session.isWatching)
        #expect(call.waiting == 0)
        await call.sharing.setSharing(true)
        #expect(call.session.isWatching)

        await call.join(again: 2)
        call.rig.server.stop()
        await call.leave()
        #expect(await waitUntil { await call.status == .waiting })
        await call.sharing.setSharing(false)
        #expect(call.status == .sharingOff)
        #expect(call.waiting == 0)
    }
}
