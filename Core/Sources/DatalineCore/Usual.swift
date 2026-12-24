struct Usual: Sendable {
    enum Trouble: CaseIterable, Sendable {
        case lost
        case slow
    }

    struct Radio: Sendable {
        var signalDBm: Double
        var noiseDBm: Double?
        var linkRateMbps: Double?

        init?(_ readings: [WiFiReading]) {
            guard let signal = readings.map({ Double($0.signalDBm) }).quantile(0.5) else { return nil }
            signalDBm = signal
            noiseDBm = readings.compactMap(\.noiseDBm).map(Double.init).quantile(0.5)
            linkRateMbps = readings.compactMap(\.linkRateMbps).quantile(0.5)
        }
    }

    private static let sharedDelayMs = CallGrade.poorJitterMs / 2

    private var delays: [Leg: [Double?]] = [:]
    private var tallies: [Trouble: [Leg: BadCount]] = [:]
    private var ownTallies: [Trouble: [Leg: BadCount]] = [:]
    private var longestSilences: [Leg: Int] = [:]
    private(set) var radio: Radio?

    init(_ beats: [Beat], orDelaysFrom window: [Beat]) {
        let timed = beats.count < Evidence.fewestUsualReplies ? beats + window : beats.suffix(CallWatch.windowBeats)
        for leg in Leg.allCases {
            let targets = timed.map { $0.replies(of: leg).count }.max() ?? 0
            delays[leg] = (0..<targets).map { target in
                timed.compactMap { beat in
                    let replies = beat.replies(of: leg)
                    return replies.indices.contains(target) ? replies[target].milliseconds : nil
                }.quantile(0.5)
            }
        }
        for trouble in Trouble.allCases {
            for leg in Leg.allCases {
                tallies[trouble, default: [:]][leg] = beats.reduce(into: BadCount()) { tally, beat in
                    for case let isBad? in bad(trouble, leg, in: beat) { tally.add(bad: isBad) }
                }
                guard leg != .internet else { continue }
                longestSilences[leg] = beats.reduce(into: (now: 0, longest: 0)) { run, beat in
                    run.now = beat.replies(of: leg).contains(.silent) ? run.now + 1 : 0
                    run.longest = max(run.longest, run.now)
                }.longest
                ownTallies[trouble, default: [:]][leg] = beats.reduce(into: BadCount()) { tally, beat in
                    if let isBad = badOnItsOwn(trouble, leg, in: beat) { tally.add(bad: isBad) }
                }
            }
        }
        radio = beats.count < Evidence.fewestUsualReplies ? nil : Radio(beats.compactMap(\.link.reading))
    }

    func tally(_ trouble: Trouble, _ leg: Leg) -> BadCount {
        tallies[trouble]?[leg] ?? BadCount()
    }

    func ownTally(_ trouble: Trouble, _ leg: Leg) -> BadCount {
        ownTallies[trouble]?[leg] ?? BadCount()
    }

    func longestSilence(_ leg: Leg) -> Int {
        longestSilences[leg] ?? 0
    }

    func answered(_ leg: Leg) -> Bool {
        let lost = tally(.lost, leg)
        return lost.bad < lost.total
    }

    func bad(_ trouble: Trouble, _ leg: Leg, in beat: Beat) -> [Bool?] {
        let limit = leg == .internet ? CallGrade.poorJitterMs : max(Self.sharedDelayMs, (internetExtraDelay(in: beat) ?? 0) / 2)
        return beat.replies(of: leg).enumerated().map { target, reply in
            switch (trouble, reply) {
            case (_, .notProbed), (.slow, .silent): nil
            case (.lost, _): reply == .silent
            case (.slow, .answered(let milliseconds)):
                extraDelay(milliseconds, leg, target) > limit
            }
        }
    }

    func internetBad(in beat: Beat) -> [Bool] {
        zip(beat.internet, bad(.slow, .internet, in: beat)).compactMap { reply, slow in
            switch reply {
            case .notProbed: nil
            case .silent: true
            case .answered(let milliseconds): slow == true || milliseconds > CallGrade.poorLatencyMs
            }
        }
    }

    func badOnItsOwn(_ trouble: Trouble, _ leg: Leg, in beat: Beat) -> Bool? {
        switch trouble {
        case .lost:
            return beat.internetSilent ? nil : bad(.lost, leg, in: beat).first ?? nil
        case .slow:
            guard let internet = internetExtraDelay(in: beat), let milliseconds = beat.replies(of: leg).first?.milliseconds else { return nil }
            return extraDelay(milliseconds, leg, 0) - internet > Self.sharedDelayMs
        }
    }

    private func internetExtraDelay(in beat: Beat) -> Double? {
        beat.internet.enumerated().compactMap { target, reply in reply.milliseconds.map { max(0, extraDelay($0, .internet, target)) } }.min()
    }

    private func extraDelay(_ milliseconds: Double, _ leg: Leg, _ target: Int) -> Double {
        let usual = delays[leg] ?? []
        return milliseconds - ((usual.indices.contains(target) ? usual[target] : nil) ?? 0)
    }
}

extension Usual.Radio {
    private static let weakSignalDBm = -75.0
    private static let weakSignalFallDB = 8.0
    private static let signalFallDB = 15.0
    private static let noiseRiseDB = 10.0
    private static let linkRateShare = 0.25

    func changed(from usual: Self) -> Bool {
        let fall = usual.signalDBm - signalDBm
        if fall >= Self.signalFallDB || (signalDBm < Self.weakSignalDBm && fall >= Self.weakSignalFallDB) { return true }
        guard let noiseDBm, let usualNoise = usual.noiseDBm else { return false }
        return noiseDBm - usualNoise >= Self.noiseRiseDB
    }

    func isSteady(comparedWith usual: Self) -> Bool {
        signalDBm >= Self.weakSignalDBm && !changed(from: usual)
    }

    func isPoor(comparedWith usual: Self?) -> Bool {
        guard let usual else { return signalDBm < Self.weakSignalDBm }
        guard let linkRateMbps, let usualRate = usual.linkRateMbps else { return false }
        return linkRateMbps <= usualRate * Self.linkRateShare
    }
}

extension [Double] {
    func quantile(_ share: Double) -> Double? {
        isEmpty ? nil : sorted()[Int(Double(count - 1) * share)]
    }
}
