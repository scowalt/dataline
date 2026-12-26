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

    @Test func aFailedInstallerLetsTheNextOneStart() async throws {
        await #expect(throws: Failed.self) {
            try await OneAtATime(lock: lock).run { throw Failed() }
        }
        var ran = false
        try await OneAtATime(lock: lock).run { ran = true }
        #expect(ran)
    }
}
