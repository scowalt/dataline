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
}

public enum CallChange: Sendable, Equatable {
    case started(app: String, at: Date)
    case ended(app: String, at: Date)
}

public struct CallPresence: Sendable {
    static let callAppPrefix = "us.zoom."
    public static let graceSeconds = 15.0

    private var call: (app: String, lastActive: Date)?

    public init() {}

    public mutating func add(_ uses: [AudioUse], at time: Date) -> CallChange? {
        let callApps = uses.filter { $0.bundleID.hasPrefix(Self.callAppPrefix) }
        guard let current = call else {
            guard let speaker = callApps.first(where: \.input) else { return nil }
            call = (speaker.bundleID, time)
            return .started(app: speaker.bundleID, at: time)
        }
        if callApps.contains(where: { $0.input || $0.output }) {
            call = (current.app, time)
            return nil
        }
        guard time.timeIntervalSince(current.lastActive) >= Self.graceSeconds else { return nil }
        call = nil
        return .ended(app: current.app, at: current.lastActive)
    }
}
