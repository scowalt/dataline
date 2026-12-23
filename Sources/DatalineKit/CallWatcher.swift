#if os(macOS)
import DatalineCore
import DatalineSharing
import Foundation
import os

@MainActor
public final class CallWatcher {
    private struct Call {
        var monitor: CallMonitor
        var task: Task<Void, Never>
    }

    private nonisolated static let logger = Logger(subsystem: "com.scowalt.dataline", category: "calls")

    public var updated: (CallRecord) -> Void = { _ in }
    public var ended: (UUID, CallRecord) -> Void = { _, _ in }

    #if DEBUG
    public var fault: Fault?
    #endif

    private let outbox: ReportOutbox
    private var listening: Task<Void, Never>?
    private var call: Call?
    private var generation = 0

    public init(outbox: ReportOutbox) {
        self.outbox = outbox
    }

    public var isWatching: Bool { listening != nil }

    public func start(_ changes: AsyncStream<CallChange> = CallDetector.changes()) {
        guard listening == nil else { return }
        let started = generation
        listening = Task {
            for await change in changes {
                guard generation == started else { return }
                switch change {
                case .started(let app, _):
                    await begin(app: app, generation: started)
                case .ended(_, let lastActive):
                    await finish(by: lastActive.addingTimeInterval(CallPresence.graceSeconds))
                }
            }
        }
    }

    public func stop() {
        generation += 1
        listening?.cancel()
        listening = nil
        call?.task.cancel()
        call = nil
    }

    private func finish(by end: Date) async {
        guard let call else { return }
        self.call = nil
        await call.monitor.end(by: end)
        call.task.cancel()
    }

    private func begin(app: String, generation started: Int) async {
        guard call == nil, let recording = await outbox.begin(), generation == started else { return }
        let monitor = CallMonitor(app: app)
        #if DEBUG
        if let fault { await monitor.simulate(fault) }
        #endif
        let outbox = outbox
        let task = Task {
            var closed = 0
            let record = await monitor.run(
                save: { record in
                    do {
                        try await outbox.save(record, as: recording)
                    } catch {
                        Self.logger.error("Couldn't save the call record: \(error.localizedDescription, privacy: .public)")
                    }
                },
                changed: { record in
                    await MainActor.run {
                        guard self.generation == started else { return }
                        self.updated(record)
                        let nowClosed = record.incidents.count { $0.end != nil }
                        if nowClosed > closed { Task { await outbox.flush() } }
                        closed = nowClosed
                    }
                }
            )
            await outbox.finish(recording)
            guard generation == started else { return }
            ended(recording.id, record)
            await outbox.flush()
        }
        call = Call(monitor: monitor, task: task)
    }
}
#endif
