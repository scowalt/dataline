import Foundation

public struct LatencyStats: Sendable, Equatable, Codable {
    public var medianMs: Double
    public var jitterMs: Double
    public var lossPercent: Double

    public init?(samples: [Double?]) {
        let answered = samples.compactMap(\.self)
        guard !answered.isEmpty else { return nil }
        let sorted = answered.sorted()
        let middle = sorted.count / 2
        medianMs = sorted.count.isMultiple(of: 2) ? (sorted[middle - 1] + sorted[middle]) / 2 : sorted[middle]
        let steps = zip(answered, answered.dropFirst()).map { abs($1 - $0) }
        jitterMs = steps.isEmpty ? 0 : steps.reduce(0, +) / Double(steps.count)
        lossPercent = Double(samples.count - answered.count) / Double(samples.count) * 100
    }

    public init(medianMs: Double, jitterMs: Double, lossPercent: Double) {
        self.medianMs = medianMs
        self.jitterMs = jitterMs
        self.lossPercent = lossPercent
    }
}

public enum CallGrade: Sendable, Equatable {
    case good
    case fair
    case poor

    static let goodLatencyMs = 150.0
    static let goodJitterMs = 30.0
    static let goodLossPercent = 1.0
    static let poorLatencyMs = 300.0
    static let poorJitterMs = 50.0
    static let poorLossPercent = 3.0

    public init(_ stats: LatencyStats) {
        if stats.medianMs > Self.poorLatencyMs || stats.jitterMs > Self.poorJitterMs || stats.lossPercent > Self.poorLossPercent {
            self = .poor
        } else if stats.medianMs <= Self.goodLatencyMs && stats.jitterMs <= Self.goodJitterMs && stats.lossPercent <= Self.goodLossPercent {
            self = .good
        } else {
            self = .fair
        }
    }

    public var summary: String {
        switch self {
        case .good: "Good for video calls"
        case .fair: "Fine for browsing, calls may stutter"
        case .poor: "Calls and video will struggle"
        }
    }
}

public struct Quality: Sendable, Equatable {
    public var router: LatencyStats?
    public var internet: LatencyStats?

    public init(router: LatencyStats?, internet: LatencyStats?) {
        self.router = router
        self.internet = internet
    }

    public var grade: CallGrade? { internet.map(CallGrade.init) }
}

public struct SpeedResult: Sendable, Equatable {
    public var downloadMbps: Double
    public var uploadMbps: Double

    public init(downloadMbps: Double, uploadMbps: Double) {
        self.downloadMbps = downloadMbps
        self.uploadMbps = uploadMbps
    }

    public static func mbps(bytes: Int, seconds: Double) -> Double {
        guard seconds > 0 else { return 0 }
        return Double(bytes) * 8 / seconds / 1_000_000
    }
}
