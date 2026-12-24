#if os(macOS)
import DatalineCore
import DatalineKit
import DatalineSharing
import Foundation
import Observation
import os

@Observable
public final class CallSharing {
    static let productionServer = URL(string: "https://dataline.scowalt.com")!

    public struct Consent: Equatable {
        enum Phase: Equatable {
            case asking
            case linking
            case failed(Sharing.LinkProblem)
        }

        public let link: JoinLink
        var openAtLogin = true
        var phase = Phase.asking
    }

    private struct Finished {
        var id: UUID
        var record: CallRecord
        var stopped: ReportStatus?
    }

    public private(set) var state = SharingState.notLinked
    public var consent: Consent?

    private(set) var drop: SteadyDrop?
    private var finished: Finished?
    private var acceptedReports: Set<UUID> = []
    private var rejectedReports: Set<UUID> = []

    private let sharing: Sharing
    private let watcher: CallWatcher
    private var isSample = false

    #if DEBUG
    public var changes: () -> AsyncStream<CallChange> = { CallDetector.changes() }
    public var fault: Fault? {
        get { watcher.fault }
        set { watcher.fault = newValue }
    }
    #else
    private let changes: () -> AsyncStream<CallChange> = { CallDetector.changes() }
    #endif

    public init(arguments: [String]) {
        var server = Self.productionServer
        #if DEBUG
        if let index = arguments.firstIndex(of: "-server"), arguments.indices.contains(index + 1) {
            guard let url = URL(string: arguments[index + 1]), url.scheme == "https", url.host() != nil else {
                fatalError("-server takes an https URL, not \(arguments[index + 1])")
            }
            server = url
        }
        #endif
        let bundle = Bundle.main
        sharing = Sharing(
            client: SharingClient(server: server),
            directory: URL.applicationSupportDirectory.appending(path: "Reports", directoryHint: .isDirectory),
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            defaults: UserDefaults.standard,
            tokens: KeychainTokens(service: bundle.bundleIdentifier ?? "com.scowalt.dataline"),
            loginItem: OpenAtLogin()
        )
        watcher = CallWatcher(outbox: sharing.outbox)
        state = sharing.state
        #if DEBUG
        if let index = arguments.firstIndex(of: "-call"), arguments.indices.contains(index + 1), let sample = CallSample(rawValue: arguments[index + 1]) {
            show(sample)
        }
        #endif
    }

    public func start() {
        guard !isSample else { return }
        sharing.stateChanged = { [weak self] in self?.follow() }
        sharing.accepted = { [weak self] id in self?.acceptedReports.insert(id) }
        sharing.rejected = { [weak self] id, status in
            Self.log("The server refused report \(id) with \(status)")
            self?.rejectedReports.insert(id)
        }
        watcher.updated = { [weak self] record in
            self?.follow(record)
        }
        watcher.ended = { [weak self] id, record in
            self?.drop = nil
            self?.finished = record.incidents.isEmpty ? nil : Finished(id: id, record: record)
        }
        Task {
            await sharing.start()
            follow()
            await sharing.sendWhatIsDue()
        }
        Task {
            for await _ in PathChanges.stream() {
                await sharing.sendWhatIsDue()
            }
        }
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3600))
                await sharing.sendWhatIsDue()
            }
        }
    }

    var summary: CallScreen? {
        guard let finished else { return nil }
        let status: ReportStatus = if acceptedReports.contains(finished.id) {
            .sent
        } else if rejectedReports.contains(finished.id) {
            .rejected
        } else {
            finished.stopped ?? .waiting
        }
        return CallScreen(call: finished.record, report: status)
    }

    public var isInDrop: Bool { drop != nil }

    public func open(_ url: URL) {
        guard let link = JoinLink(url), consent?.phase != .linking else { return }
        consent = Consent(link: link)
    }

    func share() {
        guard let asked = consent, asked.phase != .linking else { return }
        consent?.phase = .linking
        Task {
            do {
                try await sharing.link(asked.link, openAtLogin: asked.openAtLogin)
                consent = nil
            } catch {
                consent?.phase = .failed(error as? Sharing.LinkProblem ?? .unreachable)
            }
        }
    }

    func declineConsent() {
        consent = nil
    }

    func setSharing(_ on: Bool) {
        guard !isSample else { return }
        Task { await sharing.setSharing(on) }
    }

    func removeLink() {
        guard !isSample else { return }
        drop = nil
        finished = nil
        Task { await sharing.remove() }
    }

    func dismissSummary() {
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

    private func follow(_ record: CallRecord) {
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

    private static func log(_ message: String) {
        Logger(subsystem: "com.scowalt.dataline", category: "sharing").error("\(message, privacy: .public)")
    }

    #if DEBUG
    private func show(_ sample: CallSample) {
        isSample = true
        state = sample.state
        if let record = sample.live { follow(record) }
        if let record = sample.finished {
            let id = UUID()
            finished = Finished(id: id, record: record)
            if sample == .sent { acceptedReports.insert(id) }
        }
        guard sample == .consent || sample == .consentRefused,
              let link = URL(string: "dataline://link?code=sample-sample-sample").flatMap(JoinLink.init)
        else { return }
        consent = Consent(link: link)
        if sample == .consentRefused { consent?.phase = .failed(.linkDoesNotWork) }
    }
    #endif
}
#endif
