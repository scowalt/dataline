import AppKit
import DatalineInstaller

struct RunningDataline {
    private struct StillRunning: Error {}

    private let copies: [NSRunningApplication]
    private let openedFrom: [URL]

    init() {
        copies = NSRunningApplication.runningApplications(withBundleIdentifier: AppOnDisk.bundleID)
        openedFrom = copies.compactMap(\.bundleURL)
    }

    func isRunning(from app: URL) -> Bool {
        openedFrom.contains { $0.standardizedFileURL == app.standardizedFileURL }
    }

    func quit() async throws {
        copies.forEach { $0.terminate() }
        if await haveQuit(within: 10) { return }
        copies.forEach { $0.forceTerminate() }
        guard await haveQuit(within: 5) else { throw StillRunning() }
    }

    func openAgain() async {
        guard copies.contains(where: \.isTerminated) else { return }
        for url in openedFrom {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        }
    }

    private func haveQuit(within seconds: TimeInterval) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if copies.allSatisfy(\.isTerminated) { return true }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }
}
