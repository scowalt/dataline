import Foundation
import Network

public enum PathChanges {
    public static func stream() -> AsyncStream<Void> {
        AsyncStream { continuation in
            let monitor = NWPathMonitor()
            let first = Once()
            monitor.pathUpdateHandler = { _ in
                if !first.claim() { continuation.yield() }
            }
            continuation.onTermination = { _ in monitor.cancel() }
            monitor.start(queue: DispatchQueue(label: "dataline.path.changes"))
        }
    }
}
