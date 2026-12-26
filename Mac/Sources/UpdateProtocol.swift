#if DIRECT_DOWNLOAD
import Foundation

nonisolated enum Download {
    static let team = "RZRH5QZCC6"
    static let app = "com.scowalt.dataline"
    static let service = app + ".updater"
    static let previousProcess = "DATALINE_REPLACES"

    static func requirement(_ id: String) -> String {
        """
        identifier "\(id)" and anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
        and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "\(team)"
        """
    }
}

@objc nonisolated enum UpdateResult: Int, Sendable {
    case completed, deferred, failed

    var retryDelay: Duration {
        switch self {
        case .completed: .seconds(6 * 3600)
        case .deferred: .zero
        case .failed: .seconds(15 * 60)
        }
    }
}

@objc nonisolated protocol UpdateService {
    func check(reply: @escaping @Sendable (UpdateResult) -> Void)
}

@objc nonisolated protocol UpdateGate {
    func isQuiet(reply: @escaping @Sendable (Bool) -> Void)
    func handOver(to pid: Int32, reply: @escaping @Sendable (UpdateResult) -> Void)
}
#endif
