import DatalineCore
import Foundation

public actor ReportOutbox {
    public struct Recording: Sendable, Equatable {
        public let id: UUID
        let generation: Int
    }

    public enum Failure: String, Sendable {
        case read = "outbox_read"
        case decode = "outbox_decode"
        case write = "outbox_write"
    }

    public enum Event: Sendable, Equatable {
        case accepted(UUID)
        case rejected(UUID, status: Int)
        case expired(UUID)
        case refused
    }

    public static let defaultRetryDelays: [Duration] = [.seconds(5), .seconds(30), .seconds(120), .seconds(300)]
    static let maximumAge: TimeInterval = 14 * 24 * 60 * 60

    private let directory: URL
    private let client: SharingClient
    private let appVersion: String
    private let retryDelays: [Duration]
    private let now: @Sendable () -> Date
    private let token: @Sendable () -> TokenReading
    private let report: @Sendable (Failure) -> Void
    private let notify: @Sendable (Event) async -> Void

    private var isOpen = false
    private var generation = 0
    private var live: Set<UUID> = []
    private var flushing: Task<Void, Never>?
    private var flushAgain = false
    private var sending: Task<Void, Error>?
    private var retry: Task<Void, Never>?
    private var failures = 0

    public init(
        directory: URL,
        client: SharingClient,
        appVersion: String,
        retryDelays: [Duration] = ReportOutbox.defaultRetryDelays,
        now: @escaping @Sendable () -> Date = { Date() },
        token: @escaping @Sendable () -> TokenReading,
        report: @escaping @Sendable (Failure) -> Void = { _ in },
        notify: @escaping @Sendable (Event) async -> Void
    ) {
        self.directory = directory
        self.client = client
        self.appVersion = appVersion
        self.retryDelays = retryDelays
        self.now = now
        self.token = token
        self.report = report
        self.notify = notify
    }

    public func open() {
        isOpen = true
    }

    public func close() {
        isOpen = false
        generation += 1
        live = []
        sending?.cancel()
        retry?.cancel()
        retry = nil
        failures = 0
        try? FileManager.default.removeItem(at: directory)
    }

    public func begin() -> Recording? {
        guard isOpen else { return nil }
        let recording = Recording(id: UUID(), generation: generation)
        live.insert(recording.id)
        return recording
    }

    public func save(_ record: CallRecord, as recording: Recording) throws {
        guard isOpen, recording.generation == generation else { return }
        try write(record, id: recording.id)
    }

    public func finish(_ recording: Recording) {
        live.remove(recording.id)
    }

    public func recover() {
        for (id, record) in pending() where record.end == nil && !live.contains(id) {
            var record = record
            record.closeAtLastBeat()
            try? write(record, id: id)
        }
    }

    public func holds(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: url(id).path(percentEncoded: false))
    }

    public func flush() async {
        if let flushing {
            flushAgain = true
            await flushing.value
            return
        }
        let task = Task {
            repeat {
                flushAgain = false
                await sendPending()
            } while flushAgain
            flushing = nil
        }
        flushing = task
        await task.value
    }

    private func sendPending() async {
        let started = generation
        for (id, record) in pending() {
            guard isOpen, generation == started else { return }
            let last = record.end ?? record.lastBeat ?? record.start
            if now().timeIntervalSince(last) > Self.maximumAge {
                remove(id)
                await notify(.expired(id))
                continue
            }
            let token: String
            switch self.token() {
            case .token(let found): token = found
            case .missing:
                close()
                await notify(.refused)
                return
            case .unreadable:
                scheduleRetry()
                return
            }
            guard let body = try? CallReport.body(for: record, appVersion: appVersion) else { return }
            let client = client
            let send = Task { try await client.put(body, id: id, token: token) }
            sending = send
            let result = await send.result
            guard generation == started else { return }
            switch result {
            case .success:
                failures = 0
                retry?.cancel()
                retry = nil
                if record.end != nil {
                    remove(id)
                    await notify(.accepted(id))
                }
            case .failure(SharingClient.Failure.unauthorized):
                close()
                await notify(.refused)
                return
            case .failure(SharingClient.Failure.rejected(let status)):
                await reject(id, record, status: status)
            case .failure(SharingClient.Failure.notFound):
                await reject(id, record, status: 404)
            case .failure:
                scheduleRetry()
                return
            }
        }
    }

    private func reject(_ id: UUID, _ record: CallRecord, status: Int) async {
        guard record.end != nil else { return }
        remove(id)
        await notify(.rejected(id, status: status))
    }

    private func scheduleRetry() {
        guard !retryDelays.isEmpty else { return }
        let delay = retryDelays[min(failures, retryDelays.count - 1)]
        failures += 1
        retry?.cancel()
        retry = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await flush()
        }
    }

    private func url(_ id: UUID) -> URL {
        directory.appending(path: "\(id.uuidString.lowercased()).json")
    }

    private func write(_ record: CallRecord, id: UUID) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try CallRecord.encoder().encode(record).write(to: url(id), options: .atomic)
        } catch {
            reportStorageError(error, as: .write, at: url(id))
            throw error
        }
    }

    private func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: url(id))
    }

    private func reportStorageError(_ error: Error, as failure: Failure, at file: URL) {
        guard isOpen else { return }
        if let error = error as? CocoaError {
            switch error.code {
            case .fileReadNoPermission, .fileWriteNoPermission, .userCancelled: return
            case .fileNoSuchFile, .fileReadNoSuchFile:
                guard FileManager.default.fileExists(atPath: file.path) else { return }
            default: break
            }
        }
        report(failure)
    }

    private func pending() -> [(UUID, CallRecord)] {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))
        } catch {
            reportStorageError(error, as: .read, at: directory)
            return []
        }
        return names.compactMap { name -> (UUID, CallRecord)? in
            guard name.hasSuffix(".json"), let id = UUID(uuidString: String(name.dropLast(5))) else { return nil }
            let data: Data
            do {
                data = try Data(contentsOf: url(id))
            } catch {
                reportStorageError(error, as: .read, at: url(id))
                remove(id)
                return nil
            }
            do {
                return (id, try CallRecord.decoder().decode(CallRecord.self, from: data))
            } catch {
                reportStorageError(error, as: .decode, at: url(id))
                remove(id)
                return nil
            }
        }
        .sorted { $0.1.start < $1.1.start }
    }
}
