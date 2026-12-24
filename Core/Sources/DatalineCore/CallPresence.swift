import Foundation

public struct AudioUse: Sendable, Equatable {
    public var bundleID: String
    public var input: Bool
    public var output: Bool

    public init(bundleID: String, input: Bool, output: Bool) {
        self.bundleID = bundleID
        self.input = input
        self.output = output
    }

    public var isCallApp: Bool { bundleID.hasPrefix("us.zoom.") }
}

public enum CallChange: Sendable, Equatable {
    case started(app: String, at: Date)
    case ended(app: String, at: Date)
}

public struct CallPresence: Sendable {
    private enum State: Sendable {
        case idle
        case playing(since: Date)
        case inCall(app: String, lastActive: Date)
    }

    public static let graceSeconds = 15.0
    static let playingSecondsToStart = 20.0

    private var state = State.idle

    public init() {}

    public mutating func add(_ uses: [AudioUse], at time: Date) -> CallChange? {
        let callApps = uses.filter(\.isCallApp)
        let speaker = callApps.first(where: \.input)
        let player = callApps.first(where: \.output)
        switch state {
        case .idle, .playing:
            if let speaker { return start(speaker.bundleID, at: time) }
            guard let player else {
                state = .idle
                return nil
            }
            guard case .playing(let since) = state else {
                state = .playing(since: time)
                return nil
            }
            return time.timeIntervalSince(since) >= Self.playingSecondsToStart ? start(player.bundleID, at: time) : nil
        case .inCall(let app, let lastActive):
            if speaker != nil || player != nil {
                state = .inCall(app: app, lastActive: time)
                return nil
            }
            guard time.timeIntervalSince(lastActive) >= Self.graceSeconds else { return nil }
            state = .idle
            return .ended(app: app, at: lastActive)
        }
    }

    private mutating func start(_ app: String, at time: Date) -> CallChange {
        state = .inCall(app: app, lastActive: time)
        return .started(app: app, at: time)
    }
}
