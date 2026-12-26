import Foundation

public struct OneAtATime {
    public static var installation: Self {
        Self(lock: FileManager.default.temporaryDirectory.appendingPathComponent("com.scowalt.dataline.installer.lock"))
    }

    private let lock: URL
    private let longestWait: TimeInterval

    public init(lock: URL, longestWait: TimeInterval = 60) {
        self.lock = lock
        self.longestWait = longestWait
    }

    public func run(_ work: () async throws -> Void) async throws {
        let file = open(lock.path, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard file >= 0 else { throw Problem.couldNotInstall }
        defer { close(file) }
        let start = ProcessInfo.processInfo.systemUptime
        while flock(file, LOCK_EX | LOCK_NB) != 0 {
            guard errno == EWOULDBLOCK || errno == EINTR,
                  ProcessInfo.processInfo.systemUptime - start < longestWait else { throw Problem.couldNotInstall }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await work()
    }
}
