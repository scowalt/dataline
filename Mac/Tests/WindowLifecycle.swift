import AppKit

extension MacAppDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        Task {
            defer { NSApp.terminate(nil) }
            do { try await verifyLaunch() } catch { print(error) }
        }
    }

    private func verifyLaunch() async throws {
        let updates = DownloadUpdates(calls: calls)
        let missing = await withCheckedContinuation { result in
            updates.handOver(to: 0) { result.resume(returning: $0) }
        }
        guard missing == .failed, missing.retryDelay == .seconds(900), UpdateResult.deferred.retryDelay == .zero else {
            return print("Wrong retry after failed or deferred handover")
        }
        let silent = DownloadUpdates.previous != nil || ProcessInfo.processInfo.arguments.contains("-atLogin")
        try await Task.sleep(for: .seconds(2))
        if silent {
            guard mainWindow == nil else { return print("Unexpected startup window") }
        } else {
            guard let window = mainWindow else { return print("Missing startup window") }
            window.performClose(nil)
        }
        for _ in 0..<2 {
            try await Task.sleep(for: .seconds(2))
            guard mainWindow == nil else { return print("Window stayed open") }
            let opened = try await NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init())
            guard opened.processIdentifier == getpid() else { return print("Opened another copy") }
            try await Task.sleep(for: .seconds(2))
            guard let window = mainWindow else { return print("Missing window after reopen") }
            window.performClose(nil)
        }
        try await Task.sleep(for: .seconds(2))
        guard mainWindow == nil else { return print("Window stayed open") }
        print("Stayed running through two reopens and closes")
    }

    private var mainWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
    }
}
