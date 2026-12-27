import DatalineCore
import Foundation

public enum TokenReading: Sendable, Equatable {
    case token(String)
    case missing
    case unreadable
}

public protocol TokenStore: Sendable {
    func read() -> TokenReading
    func fingerprint(for token: String) -> Data
    func write(_ token: String) throws
    func delete()
}

public protocol SharingDefaults {
    func data(forKey key: String) -> Data?
    func bool(forKey key: String) -> Bool
    func object(forKey key: String) -> Any?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
}

extension UserDefaults: SharingDefaults {}

@MainActor
public protocol LoginItem {
    var isOn: Bool { get }
    func turnOn() throws
    func turnOff() throws
}

@MainActor
public final class Sharing {
    public enum LinkProblem: Error, Equatable {
        case linkDoesNotWork
        case unreachable
        case couldNotSave
    }

    public struct Keys {
        public static let state = "sharing.state"
        public static let turnedOnLoginItem = "sharing.turnedOnLoginItem"
        public static let lastCheckIn = "sharing.lastCheckIn"
    }

    static let checkInInterval: TimeInterval = 24 * 60 * 60
    static let unnamed = "the person who sent you this link"

    public private(set) var state: SharingState {
        didSet {
            guard state != oldValue else { return }
            defaults.set(try? JSONEncoder().encode(state), forKey: Keys.state)
            stateChanged?()
        }
    }

    public var stateChanged: (() -> Void)?
    public var accepted: ((UUID) -> Void)?
    public var rejected: ((UUID, Int) -> Void)?
    public var expired: ((UUID) -> Void)?
    public var relinked: (() -> Void)?
    public private(set) var outbox: ReportOutbox!

    private let client: SharingClient
    private let errors: NativeErrors
    private let appVersion: String
    private let defaults: any SharingDefaults
    private let tokens: any TokenStore
    private let loginItem: any LoginItem
    private let now: @Sendable () -> Date
    private var checkingIn: Task<Void, Error>?

    public init(
        client: SharingClient,
        directory: URL,
        appVersion: String,
        defaults: any SharingDefaults,
        tokens: any TokenStore,
        loginItem: any LoginItem,
        nativeBuild: String? = nil,
        retryDelays: [Duration] = ReportOutbox.defaultRetryDelays,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.client = client
        errors = NativeErrors(server: client.server, build: nativeBuild, defaults: defaults, tokens: tokens)
        self.appVersion = appVersion
        self.defaults = defaults
        self.tokens = tokens
        self.loginItem = loginItem
        self.now = now
        state = defaults.data(forKey: Keys.state).flatMap { try? JSONDecoder().decode(SharingState.self, from: $0) } ?? .notLinked
        outbox = ReportOutbox(
            directory: directory,
            client: client,
            appVersion: appVersion,
            retryDelays: retryDelays,
            now: now,
            token: { tokens.read() },
            report: { [errors] in errors.record($0) },
            notify: { [weak self] event in await self?.handle(event) }
        )
    }

    public func start() async {
        guard state.isOn else {
            if state != .notLinked { await outbox.close() }
            return
        }
        errors.resume()
        await outbox.open()
        if tokens.read() == .missing { return await loseLink() }
        await outbox.recover()
    }

    public func sendWhatIsDue() async {
        guard state.isOn else { return }
        if tokens.read() == .missing { return await loseLink() }
        await outbox.flush()
        await checkInIfDue()
    }

    public func link(_ link: JoinLink, openAtLogin: Bool) async throws {
        errors.revoke()
        let previous = state == .notLinked ? nil : readableToken
        let linked: SharingClient.Linked
        do {
            linked = try await client.link(code: link.code)
        } catch SharingClient.Failure.notFound {
            throw LinkProblem.linkDoesNotWork
        } catch {
            throw LinkProblem.unreachable
        }
        do {
            try tokens.write(linked.token)
        } catch {
            try? await client.deleteDevice(token: linked.token)
            throw LinkProblem.couldNotSave
        }
        cancelCheckIn()
        await outbox.close()
        await outbox.open()
        setOpenAtLogin(openAtLogin)
        defaults.removeObject(forKey: Keys.lastCheckIn)
        let name = String(linked.sharingWith.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        state = state.after(.linked(sharingWith: name.isEmpty ? Self.unnamed : name))
        errors.consent(to: linked.token)
        relinked?()
        if let previous { try? await client.deleteDevice(token: previous) }
        await checkInIfDue()
    }

    public func setSharing(_ on: Bool) async {
        let next = state.after(on ? .switchedOn : .switchedOff)
        if next.isOn {
            await outbox.open()
            errors.resume()
        } else {
            errors.pause()
        }
        state = next
        if state.isOn {
            await sendWhatIsDue()
        } else {
            cancelCheckIn()
            await outbox.close()
        }
    }

    public func remove() async {
        errors.revoke()
        let token = readableToken
        state = state.after(.removed)
        cancelCheckIn()
        await outbox.close()
        tokens.delete()
        setOpenAtLogin(false)
        defaults.removeObject(forKey: Keys.lastCheckIn)
        if let token { try? await client.deleteDevice(token: token) }
    }

    public func checkInIfDue() async {
        guard state.isOn else { return }
        if tokens.read() == .missing { return await loseLink() }
        guard checkingIn == nil, let token = readableToken else { return }
        if let last = defaults.object(forKey: Keys.lastCheckIn) as? Date, now().timeIntervalSince(last) < Self.checkInInterval { return }
        let client = client
        let appVersion = appVersion
        let request = Task { try await client.checkIn(appVersion: appVersion, token: token) }
        checkingIn = request
        let result = await request.result
        guard checkingIn == request else { return }
        checkingIn = nil
        switch result {
        case .success:
            defaults.set(now(), forKey: Keys.lastCheckIn)
        case .failure(SharingClient.Failure.unauthorized):
            guard readableToken == token else { return }
            await loseLink()
        case .failure:
            break
        }
    }

    private func cancelCheckIn() {
        checkingIn?.cancel()
        checkingIn = nil
    }

    private var readableToken: String? {
        if case .token(let token) = tokens.read() { token } else { nil }
    }

    private func loseLink() async {
        errors.pause()
        await outbox.close()
        refused()
    }

    private func setOpenAtLogin(_ wanted: Bool) {
        if wanted, !loginItem.isOn {
            if (try? loginItem.turnOn()) != nil { defaults.set(true, forKey: Keys.turnedOnLoginItem) }
        } else if !wanted, defaults.bool(forKey: Keys.turnedOnLoginItem) {
            if (try? loginItem.turnOff()) != nil { defaults.removeObject(forKey: Keys.turnedOnLoginItem) }
        }
    }

    private func handle(_ event: ReportOutbox.Event) {
        switch event {
        case .accepted(let id): accepted?(id)
        case .rejected(let id, let status): rejected?(id, status)
        case .expired(let id): expired?(id)
        case .refused: refused()
        }
    }

    private func refused() {
        errors.revoke()
        guard state.isOn else { return }
        tokens.delete()
        state = state.after(.refusedByServer)
    }
}
