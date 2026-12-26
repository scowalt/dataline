import DatalineCore
import Foundation

public protocol CallRecorder: Sendable {
    func run(save: @escaping @Sendable (CallRecord) async -> Void, changed: @escaping @Sendable (CallRecord) async -> Void) async -> CallRecord
    func end(by date: Date) async
}

public typealias MakeCallRecorder = @MainActor @Sendable (String) async -> any CallRecorder

@MainActor
final class CallWatcher {
    private final class Call {
        let app: String
        var recorder: (any CallRecorder)?
        var task: Task<Void, Never>?

        init(app: String) {
            self.app = app
        }
    }

    var updated: (CallRecord) -> Void = { _ in }
    var ended: (UUID, CallRecord, Bool) -> Void = { _, _, _ in }
    var failedToSave: (any Error) -> Void = { _ in }

    private let outbox: ReportOutbox
    private let makeRecorder: MakeCallRecorder
    private var listening: Task<Void, Never>?
    private var call: Call?
    private var listener = 0
    private var recording = 0
    private var unfinished = 0

    var isRecording: Bool { call != nil || unfinished > 0 }

    init(outbox: ReportOutbox, makeRecorder: @escaping MakeCallRecorder) {
        self.outbox = outbox
        self.makeRecorder = makeRecorder
    }

    var isWatching: Bool { listening != nil }

    func start(_ changes: AsyncStream<CallChange>) {
        guard listening == nil else { return }
        let started = listener
        listening = Task {
            for await change in changes {
                guard listener == started else { return }
                switch change {
                case .started(let app, _):
                    if call == nil { begin(app: app) }
                case .ended(_, let lastActive):
                    await finish(by: lastActive.addingTimeInterval(CallPresence.graceSeconds))
                }
            }
        }
    }

    func stop() {
        listener += 1
        listening?.cancel()
        listening = nil
        discard()
    }

    func restart() {
        guard let app = call?.app else { return }
        discard()
        begin(app: app)
    }

    private func discard() {
        recording += 1
        call?.task?.cancel()
        call = nil
    }

    private func finish(by end: Date) async {
        guard let finishing = call else { return }
        call = nil
        await finishing.recorder?.end(by: end)
        finishing.task?.cancel()
    }

    private func begin(app: String) {
        let call = Call(app: app)
        let number = recording
        let outbox = outbox
        unfinished += 1
        call.task = Task {
            defer { unfinished -= 1 }
            let recorder = await makeRecorder(app)
            guard number == recording, let file = await outbox.begin() else { return }
            call.recorder = recorder
            var closed = 0
            let record = await recorder.run(
                save: { record in
                    do {
                        try await outbox.save(record, as: file)
                    } catch {
                        await MainActor.run { self.failedToSave(error) }
                    }
                },
                changed: { record in
                    await MainActor.run {
                        guard self.recording == number else { return }
                        self.updated(record)
                        let nowClosed = record.incidents.count { $0.end != nil }
                        if nowClosed > closed { Task { await outbox.flush() } }
                        closed = nowClosed
                    }
                }
            )
            await outbox.finish(file)
            let saved = await outbox.holds(file.id)
            guard number == recording else { return }
            ended(file.id, record, saved)
            await outbox.flush()
        }
        self.call = call
    }
}
