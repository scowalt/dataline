import Foundation

public struct OneAtATime {
    private let lock: URL

    public init(lock: URL) {
        self.lock = lock
    }

    public func run(_ work: () async throws -> Void) async throws {
        let file = open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        defer { if file >= 0 { close(file) } }
        while file >= 0, flock(file, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK || errno == EINTR {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await work()
    }
}
