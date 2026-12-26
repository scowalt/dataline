import Foundation

public struct OneAtATime {
    private let lock: URL
    private let longestWait: TimeInterval

    public init(lock: URL, longestWait: TimeInterval = 60) {
        self.lock = lock
        self.longestWait = longestWait
    }

    public func run(_ work: () async throws -> Void) async throws {
        let file = open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        defer { if file >= 0 { close(file) } }
        let start = ProcessInfo.processInfo.systemUptime
        while file >= 0, flock(file, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK || errno == EINTR {
            guard ProcessInfo.processInfo.systemUptime - start < longestWait else { throw Problem.couldNotInstall }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await work()
    }
}
