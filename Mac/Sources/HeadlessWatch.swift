#if DEBUG
import AppKit
import DatalineKit

enum HeadlessWatch {
    static func startIfAsked(_ arguments: [String]) {
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        guard let seconds = value(after: "-watch").flatMap(Double.init) else { return }
        let fault = value(after: "-fault").map { text in
            guard let fault = Fault(text) else { fatalError("-fault takes <leg>@<from>-<to>, not \(text)") }
            return fault
        }
        let monitor = CallMonitor(app: "watch")
        Task {
            if let fault { await monitor.simulate(fault) }
            let run = Task { await monitor.run() }
            try? await Task.sleep(for: .seconds(seconds))
            run.cancel()
            _ = await run.value
            NSApp.terminate(nil)
        }
    }
}
#endif
