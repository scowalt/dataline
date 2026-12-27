import DatalineCore
import Foundation
import Testing
@testable import DatalineSharing

final class MemoryTokens: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var token: String?
    private var isLocked = false
    private var fingerprints: [String: Data] = [:]
    var failWrite = false

    init(_ token: String? = nil) {
        self.token = token
    }

    func lockKeychain(_ locked: Bool) { lock.withLock { isLocked = locked } }
    func read() -> TokenReading { lock.withLock { isLocked ? .unreadable : token.map(TokenReading.token) ?? .missing } }
    func fingerprint(for token: String) -> Data {
        lock.withLock {
            if let existing = fingerprints[token] { return existing }
            let id = Data(UUID().uuidString.utf8)
            fingerprints[token] = id
            return id
        }
    }
    func write(_ token: String) throws {
        if failWrite { throw CocoaError(.fileWriteUnknown) }
        lock.withLock { self.token = token }
    }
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

@MainActor
final class FakeLoginItem: LoginItem {
    var isOn = false
    func turnOn() throws { isOn = true }
    func turnOff() throws { isOn = false }
}

final class Clock: @unchecked Sendable {
    var now = Date()
}

let code = JoinLink(URL(string: "dataline://link?code=Ab3-_Ab3-_Ab3-_Ab3-_22")!)!

let serverAnswers: @Sendable (LocalServer.Request) -> LocalServer.Response = { request in
    request.path == "/v1/link" ? .init(status: 200, body: #"{"token":"new-token","sharingWith":"Sam"}"#) : .init(status: 204)
}

@MainActor
final class LinkRig {
    let server: LocalServer
    let directory = temporaryDirectory()
    let tokens = MemoryTokens()
    let loginItem = FakeLoginItem()
    let clock = Clock()
    let defaults = MemoryDefaults()

    init(server: LocalServer = LocalServer()) {
        self.server = server
        server.answer(serverAnswers)
    }

    isolated deinit {
        server.stop()
        try? FileManager.default.removeItem(at: directory)
    }

    func sharing(build: String? = "0.2.2") -> Sharing {
        let clock = clock
        return Sharing(
            client: SharingClient(server: server.url, timeout: 5),
            directory: directory,
            appVersion: "0.1.0",
            defaults: defaults,
            tokens: tokens,
            loginItem: loginItem,
            nativeBuild: build,
            retryDelays: [],
            now: { clock.now }
        )
    }

    var paths: [String] { server.requests.map { "\($0.method) \($0.path.hasPrefix("/v1/calls/") ? "/v1/calls" : $0.path)" } }

    func record(in sharing: Sharing) async throws {
        let recording = try #require(await sharing.outbox.begin())
        try await sharing.outbox.save(callRecord(), as: recording)
        await sharing.outbox.finish(recording)
    }
}
