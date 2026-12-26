import Foundation
import Testing
@testable import DatalineInstaller

@MainActor
struct OneAtATimeTests {
    struct Failed: Error {}

    let lock = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    @Test func aSecondInstallerStartsWhenTheFirstHasFinished() async throws {
        var events: [String] = []
        let first = Task {
            try await OneAtATime(lock: lock).run {
                events.append("first starts")
                try await Task.sleep(nanoseconds: 300_000_000)
                events.append("first ends")
            }
        }
        while events.isEmpty { await Task.yield() }
        try await OneAtATime(lock: lock).run { events.append("second starts") }
        try await first.value
        #expect(events == ["first starts", "first ends", "second starts"])
    }

    @Test func aFrozenInstallerEndsTheWaitWithAMessage() async throws {
        let held = open(lock.path, O_CREAT | O_RDWR, 0o600)
        defer { close(held) }
        #expect(flock(held, LOCK_EX) == 0)
        let start = Date()

        await #expect(throws: Problem.couldNotInstall) {
            try await OneAtATime(lock: lock, longestWait: 0.5).run { Issue.record("installed") }
        }

        #expect((0.5..<5).contains(Date().timeIntervalSince(start)))
    }

    @Test func anUnavailableLockDoesNotAllowAnUnlockedInstall() async {
        await #expect(throws: Problem.couldNotInstall) {
            try await OneAtATime(lock: lock.appendingPathComponent("missing")).run { Issue.record("installed") }
        }
    }

    @Test func aFailedInstallerLetsTheNextOneStart() async throws {
        await #expect(throws: Failed.self) {
            try await OneAtATime(lock: lock).run { throw Failed() }
        }
        var ran = false
        try await OneAtATime(lock: lock).run { ran = true }
        #expect(ran)
    }
}
