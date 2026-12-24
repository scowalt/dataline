#if DEBUG
import AppKit
import DatalineCore
import DatalineKit
import DatalineUI

enum HeadlessWatch {
    static func startIfAsked(_ arguments: [String], calls: CallSharing) {
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        guard let seconds = value(after: "-watch").flatMap(Double.init) else { return }
        let fault = value(after: "-fault").map { text in
            guard let fault = Fault(text) else { fatalError("-fault takes <leg>@<from>-<to>, not \(text)") }
            return fault
        }
        if calls.state.isOn {
            calls.fault = fault
            calls.changes = { simulatedCall(seconds: seconds) }
            return
        }
        let monitor = CallMonitor(app: "watch")
        let stamp = Date().formatted(.iso8601).replacingOccurrences(of: ":", with: "-")
        let url = URL.applicationSupportDirectory.appending(path: "Calls/\(stamp).json")
        Task {
            if let fault { await monitor.simulate(fault) }
            let run = Task { await monitor.run(save: { write($0, to: url) }) }
            try? await Task.sleep(for: .seconds(seconds))
            run.cancel()
            _ = await run.value
            NSApp.terminate(nil)
        }
    }

    private static func simulatedCall(seconds: Double) -> AsyncStream<CallChange> {
        AsyncStream { continuation in
            let task = Task {
                continuation.yield(.started(app: "us.zoom.xos", at: Date()))
                try? await Task.sleep(for: .seconds(seconds))
                continuation.yield(.ended(app: "us.zoom.xos", at: Date()))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private nonisolated static func write(_ record: CallRecord, to url: URL) {
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try CallRecord.encoder().encode(record).write(to: url, options: .atomic)
        } catch {
            NSLog("Couldn't save the call record: %@", error.localizedDescription)
        }
    }
}
#endif
