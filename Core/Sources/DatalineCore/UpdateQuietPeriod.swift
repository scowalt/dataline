public struct UpdateQuietPeriod: Sendable {
    private var since: Duration?
    private var last: Duration?

    public init() {}

    public mutating func ready(at now: Duration, idle: Bool) -> Bool {
        guard idle else {
            self = Self()
            return false
        }
        defer { last = now }
        guard let since, let last, now >= last, now - last <= .seconds(8) else {
            since = now
            return false
        }
        return now - since >= .seconds(45)
    }

    public static func zoomIdle(audio: [AudioUse]?, meetingProcess: Bool) -> Bool {
        guard let audio, !meetingProcess else { return false }
        return !audio.contains { $0.isCallApp && ($0.input || $0.output) }
    }
}
