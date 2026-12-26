import DatalineCore
import Foundation
import Observation

@Observable
@MainActor
public final class CallSession {
    private struct Finished {
        var id: UUID
        var record: CallRecord
        var stopped: ReportStatus?
    }

    public private(set) var state: SharingState
    public private(set) var drop: SteadyDrop?

    private var finished: Finished?
    private var acceptedReports: Set<UUID> = []
    private var undeliverable: Set<UUID> = []

    @ObservationIgnored public var log: (String) -> Void = { _ in }
    @ObservationIgnored private let sharing: Sharing
    @ObservationIgnored private var watcher: CallWatcher!
    @ObservationIgnored private let changes: () -> AsyncStream<CallChange>

    public init(sharing: Sharing, changes: @escaping () -> AsyncStream<CallChange>, makeRecorder: @escaping MakeCallRecorder) {
        self.sharing = sharing
        self.changes = changes
        state = sharing.state
        watcher = CallWatcher(outbox: sharing.outbox, makeRecorder: makeRecorder)
        watcher.updated = { [weak self] record in self?.show(record) }
        watcher.ended = { [weak self] id, record, saved in self?.close(id, record, saved: saved) }
        watcher.failedToSave = { [weak self] error in self?.log("Couldn't save the call record: \(error.localizedDescription)") }
        sharing.stateChanged = { [weak self] in self?.follow() }
        sharing.accepted = { [weak self] id in self?.acceptedReports.insert(id) }
        sharing.rejected = { [weak self] id, status in
            self?.log("The server refused report \(id) with \(status)")
            self?.undeliverable.insert(id)
        }
        sharing.expired = { [weak self] id in self?.undeliverable.insert(id) }
        sharing.relinked = { [weak self] in self?.startOver() }
    }

    public var isWatching: Bool { watcher.isWatching }
    public var isRecording: Bool { watcher.isRecording }

    public func start() async {
        await sharing.start()
        follow()
        await sharing.sendWhatIsDue()
    }

    public var summary: CallScreen? {
        guard let finished else { return nil }
        let status: ReportStatus = if acceptedReports.contains(finished.id) {
            .sent
        } else if undeliverable.contains(finished.id) {
            .rejected
        } else {
            finished.stopped ?? .waiting
        }
        return CallScreen(call: finished.record, report: status)
    }

    public func dismissSummary() {
        finished = nil
    }

    public func forgetCalls() {
        drop = nil
        finished = nil
    }

    private func follow() {
        state = sharing.state
        if state.isOn {
            watcher.start(changes())
        } else {
            watcher.stop()
            drop = nil
            finished?.stopped = if case .refused = state { .linkRefused } else { .sharingOff }
        }
    }

    private func startOver() {
        watcher.restart()
        forgetCalls()
    }

    private func show(_ record: CallRecord) {
        finished = nil
        guard case .during(let now) = CallScreen(call: record, report: .waiting) else {
            drop = nil
            return
        }
        if drop == nil {
            drop = SteadyDrop(now)
        } else {
            drop?.take(now, at: Date())
        }
    }

    private func close(_ id: UUID, _ record: CallRecord, saved: Bool) {
        drop = nil
        finished = record.incidents.isEmpty ? nil : Finished(id: id, record: record, stopped: saved ? nil : .rejected)
    }
}
