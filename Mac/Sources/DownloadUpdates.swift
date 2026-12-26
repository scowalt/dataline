#if DIRECT_DOWNLOAD
import AppKit
import DatalineCore
import DatalineKit
import DatalineUI

final class DownloadUpdates: NSObject, UpdateGate {
    static let previous = ProcessInfo.processInfo.environment[Download.previousProcess].flatMap(Int32.init)

    private var quiet = UpdateQuietPeriod()
    private let calls: CallSharing

    init(calls: CallSharing) {
        self.calls = calls
    }

    func start(ready: () -> Void) async {
        if let pid = Self.previous, let old = NSRunningApplication(processIdentifier: pid), old.bundleIdentifier == Download.app {
            let deadline = ContinuousClock.now + .seconds(20)
            while !old.isTerminated {
                guard ContinuousClock.now < deadline else { return NSApp.terminate(nil) }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        ready()
        calls.start()
        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(reset), name: NSWorkspace.didWakeNotification, object: nil)
        notifications.addObserver(self, selector: #selector(reset), name: NSWorkspace.willSleepNotification, object: nil)
        while !Task.isCancelled {
            while !sample() { try? await Task.sleep(for: .seconds(2)) }
            let result = await check()
            reset()
            switch result {
            case .current: try? await Task.sleep(for: .seconds(6 * 3600))
            case .failed: try? await Task.sleep(for: .seconds(900))
            case .deferred: continue
            }
        }
    }

    @objc private func reset() { quiet = UpdateQuietPeriod() }

    private func sample() -> Bool {
        let idle = calls.canRestart && !NSApp.windows.contains { $0.isVisible && $0.canBecomeKey } && CallDetector.zoomIdle
        return quiet.ready(at: .seconds(ProcessInfo.processInfo.systemUptime), idle: idle)
    }

    private func check() async -> UpdateResult {
        let connection = NSXPCConnection(serviceName: Download.service)
        connection.setCodeSigningRequirement(Download.requirement(Download.service))
        connection.remoteObjectInterface = NSXPCInterface(with: UpdateService.self)
        connection.exportedInterface = NSXPCInterface(with: UpdateGate.self)
        connection.exportedObject = self
        connection.resume()
        let sampling = Task {
            let deadline = ContinuousClock.now + .seconds(300)
            while !Task.isCancelled && ContinuousClock.now < deadline {
                _ = sample()
                try? await Task.sleep(for: .seconds(2))
            }
            if !Task.isCancelled { connection.invalidate() }
        }
        defer {
            sampling.cancel()
            connection.invalidate()
        }
        return await withCheckedContinuation { result in
            let service = connection.remoteObjectProxyWithErrorHandler { _ in result.resume(returning: .failed) } as! UpdateService
            service.check { result.resume(returning: $0) }
        }
    }

    nonisolated func isQuiet(reply: @escaping @Sendable (Bool) -> Void) {
        Task { @MainActor in reply(sample()) }
    }

    nonisolated func handOver(to pid: Int32, reply: @escaping @Sendable (Bool) -> Void) {
        Task { @MainActor in
            guard let next = NSRunningApplication(processIdentifier: pid), next.bundleIdentifier == Download.app,
                  next.bundleURL?.path == Bundle.main.bundleURL.path else { return reply(false) }
            let deadline = ContinuousClock.now + .seconds(10)
            while !next.isFinishedLaunching {
                guard !next.isTerminated, ContinuousClock.now < deadline else { return reply(false) }
                try? await Task.sleep(for: .milliseconds(100))
            }
            guard !next.isTerminated, sample() else { return reply(false) }
            reply(true)
            NSApp.terminate(nil)
        }
    }
}
#endif
