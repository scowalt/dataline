import Foundation

struct GradedBeat: Sendable {
    var beat: Beat
    var lost: [Bool]
    var slow: [Bool]

    var isBad: Bool { lost.contains(true) || slow.contains(true) }
    var isWhollyBad: Bool { zip(lost, slow).allSatisfy { $0 || $1 } }

    func bad(_ trouble: Usual.Trouble) -> [Bool] {
        switch trouble {
        case .lost: lost
        case .slow: slow
        }
    }
}

struct SecondGrader: Sendable {
    private var previous: [Int: Double] = [:]

    mutating func grade(_ beat: Beat) -> GradedBeat {
        var graded = GradedBeat(beat: beat, lost: [], slow: [])
        for (target, reply) in beat.internet.enumerated() where reply != .notProbed {
            let milliseconds = reply.milliseconds
            graded.lost.append(milliseconds == nil)
            graded.slow.append(milliseconds.map { $0 > CallGrade.poorLatencyMs || $0 - (previous[target] ?? $0) > CallGrade.poorJitterMs } ?? false)
            if let milliseconds { previous[target] = milliseconds }
        }
        return graded
    }
}

struct PoorSpell: Sendable {
    var troubles: Set<Usual.Trouble>
    var first: Date
    var last: Date

    init?(_ window: [GradedBeat], accepting isAccepted: (Usual.Trouble, BadCount) -> Bool = { _, _ in true }) {
        let targets = window.map(\.lost.count).max() ?? 0
        var spans: [Usual.Trouble: (first: Date, last: Date)] = [:]
        for trouble in Usual.Trouble.allCases {
            var times: [[Date]] = Array(repeating: [], count: targets)
            var internet = BadCount()
            for graded in window {
                for (target, isBad) in graded.bad(trouble).enumerated() {
                    internet.add(bad: isBad)
                    if isBad { times[target].append(graded.beat.time) }
                }
            }
            guard targets > 0, times.allSatisfy({ $0.count >= Evidence.fewestBadReplies }),
                  let first = times.compactMap(\.first).max(), let last = times.compactMap(\.last).min(), first <= last,
                  (0..<targets).allSatisfy({ Self.isPoor(trouble, window, target: $0) }),
                  isAccepted(trouble, internet)
            else { continue }
            spans[trouble] = (first, last)
        }
        guard let first = spans.values.map(\.first).min(), let last = spans.values.map(\.last).max() else { return nil }
        troubles = Set(spans.keys)
        self.first = first
        self.last = last
    }

    private static func isPoor(_ trouble: Usual.Trouble, _ window: [GradedBeat], target: Int) -> Bool {
        let replies: [Double?] = window.compactMap { graded in
            let probed = graded.beat.internet.filter { $0 != .notProbed }
            return probed.indices.contains(target) ? .some(probed[target].milliseconds) : nil
        }
        guard let stats = LatencyStats(samples: replies) else { return trouble == .lost }
        return switch trouble {
        case .lost: stats.lossPercent > CallGrade.poorLossPercent
        case .slow: stats.medianMs > CallGrade.poorLatencyMs || stats.jitterMs > CallGrade.poorJitterMs
        }
    }
}
