#if os(macOS)
import AppKit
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

    let consentRecipient: String?
    public var consent: Consent?

    private enum SetupConfirmation {
        case hidden, pending, ready
    }

    private var confirmation = SetupConfirmation.hidden

    var confirmedRecipient: String? {
        guard confirmation == .ready, case .on(let name) = state else { return nil }
        return name
    }

    private let sharing: Sharing
    private let session: CallSession
    private var sample: CallSample?

    #if DEBUG
    @ObservationIgnored public var changes: () -> AsyncStream<CallChange> {
        get { detector.changes }
        set { detector.changes = newValue }
    }
    @ObservationIgnored public var fault: Fault? {
        get { detector.fault }
        set { detector.fault = newValue }
    }
    #endif

    private let detector: Detector

    private final class Detector {
        var changes: () -> AsyncStream<CallChange> = { CallDetector.changes() }
        #if DEBUG
        var fault: Fault?
        #endif
    }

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
        consentRecipient = server == Self.productionServer ? "Scott" : nil
        let bundle = Bundle.main
        let nativeBuild: String?
        #if DEBUG
        nativeBuild = nil
        #else
        let environment = ProcessInfo.processInfo.environment
        nativeBuild = bundle.bundleIdentifier == "com.scowalt.dataline" && !arguments.contains("-demo")
            && environment["XCODE_RUNNING_FOR_PREVIEWS"] != "1" && environment["XCTestConfigurationFilePath"] == nil
            ? bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String : nil
        #endif
        sharing = Sharing(
            client: SharingClient(server: server),
            directory: URL.applicationSupportDirectory.appending(path: "Reports", directoryHint: .isDirectory),
            appVersion: bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
            defaults: UserDefaults.standard,
            tokens: KeychainTokens(service: bundle.bundleIdentifier ?? "com.scowalt.dataline"),
            loginItem: OpenAtLogin(),
            nativeBuild: nativeBuild
        )
        let detector = Detector()
        self.detector = detector
        session = CallSession(sharing: sharing, changes: { detector.changes() }, makeRecorder: { app in
            let monitor = CallMonitor(app: app)
            #if DEBUG
            if let fault = detector.fault { await monitor.simulate(fault) }
            #endif
            return monitor
        })
        session.log = { message in
            Logger(subsystem: "com.scowalt.dataline", category: "sharing").error("\(message, privacy: .public)")
        }
        #if DEBUG
        if let index = arguments.firstIndex(of: "-call"), arguments.indices.contains(index + 1) {
            sample = CallSample(rawValue: arguments[index + 1])
            if sample == .consent || sample == .consentRefused {
                consent = URL(string: "dataline://link?code=sample-sample-sample").flatMap(JoinLink.init).map { Consent(link: $0) }
                if sample == .consentRefused { consent?.phase = .failed(.linkDoesNotWork) }
            }
        }
        #endif
        NotificationCenter.default.addObserver(self, selector: #selector(windowWillClose), name: NSWindow.willCloseNotification, object: nil)
    }

    @objc private func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.identifier?.rawValue.hasPrefix("main") == true else { return }
        dismissConfirmation()
    }

    func dismissConfirmation() {
        confirmation = .hidden
    }

    public func start() {
        guard sample == nil else { return }
        change { await self.session.start() }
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

    public var state: SharingState {
        sample?.state ?? session.state
    }

    var drop: SteadyDrop? {
        guard let sample else { return session.drop }
        guard let record = sample.live, case .during(let drop) = CallScreen(call: record, report: .waiting) else { return nil }
        return SteadyDrop(drop)
    }

    var summary: CallScreen? {
        guard let sample else { return session.summary }
        return sample.finished.flatMap { CallScreen(call: $0, report: sample == .waiting ? .waiting : .sent) }
    }

    public var isInDrop: Bool { drop != nil }
    public var canRestart: Bool { consent == nil && !session.isRecording && pendingChanges == 0 }

    private var pendingChanges = 0

    private func change(_ work: @escaping @MainActor () async -> Void) {
        pendingChanges += 1
        Task {
            defer { pendingChanges -= 1 }
            await work()
        }
    }

    public func open(_ url: URL) {
        guard let link = JoinLink(url), consent?.phase != .linking else { return }
        dismissConfirmation()
        consent = Consent(link: link)
    }

    func share() {
        guard let asked = consent, asked.phase != .linking else { return }
        consent?.phase = .linking
        confirmation = .pending
        change { [self] in
            do {
                try await sharing.link(asked.link, openAtLogin: asked.openAtLogin)
                confirmation = confirmation == .pending && state.isOn ? .ready : .hidden
                consent = nil
            } catch {
                dismissConfirmation()
                consent?.phase = .failed(error as? Sharing.LinkProblem ?? .unreachable)
            }
        }
    }

    func declineConsent() {
        consent = nil
    }

    func setSharing(_ on: Bool) {
        guard sample == nil else { return }
        dismissConfirmation()
        change { await self.sharing.setSharing(on) }
    }

    func removeLink() {
        guard sample == nil else { return }
        dismissConfirmation()
        session.forgetCalls()
        change { await self.sharing.remove() }
    }

    func dismissSummary() {
        session.dismissSummary()
    }
}
#endif
