import DatalineCore
import Foundation
@testable import DatalineSharing

final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var isLocked = false

    init(_ token: String? = nil) {
        self.token = token
    }

    func lockKeychain(_ locked: Bool) { lock.withLock { isLocked = locked } }
    func read() -> TokenReading { lock.withLock { isLocked ? .unreadable : token.map(TokenReading.token) ?? .missing } }
    func write(_ token: String) throws { lock.withLock { self.token = token } }
    func delete() { lock.withLock { token = nil } }
}

final class MemoryDefaults: SharingDefaults {
    private var values: [String: Any] = [:]

    func data(forKey key: String) -> Data? { values[key] as? Data }
    func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    func object(forKey key: String) -> Any? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value }
    func removeObject(forKey key: String) { values[key] = nil }
}

actor Events {
    private(set) var all: [ReportOutbox.Event] = []
    func add(_ event: ReportOutbox.Event) { all.append(event) }
}

func temporaryDirectory() -> URL {
    URL.temporaryDirectory.appending(path: "dataline-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
}

func files(in directory: URL) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
}

func callRecord(start: Date = Date().addingTimeInterval(-600), finished: Bool = true) -> CallRecord {
    var watch = CallWatch(app: "us.zoom.xos", start: start, path: PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1"]))
    var notes = CallNotes(timeZone: "UTC")
    func play(_ seconds: Range<Int>, internet: Double?) {
        for second in seconds {
            let beat = Beat(
                time: start.addingTimeInterval(Double(second)),
                link: .wifi(WiFiReading(signalDBm: -50)),
                route: .direct,
                router: .answered(milliseconds: 3),
                homeBox: .notProbed,
                ispEdge: .notProbed,
                internet: [Reply(milliseconds: internet)]
            )
            watch.add(beat)
            notes.add(beat)
        }
    }
    play(0..<10, internet: 20)
    play(10..<20, internet: nil)
    if finished {
        play(20..<30, internet: 20)
        watch.end(at: start.addingTimeInterval(30))
    }
    return notes.annotate(watch.record)
}

func waitUntil(_ condition: @Sendable () async -> Bool) async -> Bool {
    for _ in 0..<400 {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(10))
    }
    return false
}
