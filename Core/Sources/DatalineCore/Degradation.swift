import Foundation

struct Degradation: Sendable {
    var end: Date
    var quietBeats = 0
    private(set) var culprit = Culprit.undetermined(.noHealthyBaseline)

    private let onCable: Bool
    private var evidence: Evidence
    private var sinceProblem: [Beat] = []
    private var readingsBeforeDrop: [WiFiReading]
    private var droppedBeats = 0
    private var badTimes: [Date] = []
    private var window: [GradedBeat] = []

    init(usual: Usual, before lead: [Beat], end: Date, onCable: Bool) {
        self.end = end
        self.onCable = onCable
        evidence = Evidence(.degraded, usual: usual, before: lead.suffix(CallWatch.windowBeats))
        readingsBeforeDrop = lead.compactMap(\.link.reading).suffix(CallWatch.silentBeatsToOpen)
    }

    mutating func judge() {
        culprit = droppedBeats > evidence.wholeBadBeats
            ? .lostLink(after: readingsBeforeDrop, usual: evidence.usual, onCable: onCable)
            : .judge(evidence, onCable: onCable)
    }

    @discardableResult
    mutating func add(_ beat: Beat) -> Bool {
        let graded = GradedBeat(beat, usual: evidence.usual)
        window.append(graded)
        if window.count > CallWatch.windowBeats { window.removeFirst() }
        guard beat.link != .disconnected else {
            droppedBeats += 1
            badTimes.append(beat.time)
            return true
        }
        if droppedBeats == 0, let reading = beat.link.reading {
            readingsBeforeDrop = (readingsBeforeDrop + [reading]).suffix(CallWatch.silentBeatsToOpen)
        }
        sinceProblem.append(beat)
        guard graded.targets.contains(true) else { return false }
        badTimes.append(beat.time)
        for beat in sinceProblem { evidence.add(beat) }
        sinceProblem = []
        return true
    }

    mutating func addAndJudge(_ beat: Beat) {
        if add(beat) { judge() }
    }

    func end(before outage: Date) -> Date? {
        let earlier = badTimes.filter { $0 < outage }
        return earlier.count < Evidence.fewestBadReplies ? nil : earlier.last
    }

    var lastProblem: Date? { Problems(window)?.last }
}

struct GradedBeat: Sendable {
    var time: Date
    var targets: [Bool]

    init(_ beat: Beat, usual: Usual) {
        time = beat.time
        targets = usual.internetBad(in: beat)
    }
}

struct Problems {
    var first: Date
    var last: Date
    private var internet = BadCount()

    init?(_ window: [GradedBeat]) {
        var times: [[Date]] = []
        for beat in window {
            for (target, isBad) in beat.targets.enumerated() {
                while times.count <= target { times.append([]) }
                if isBad { times[target].append(beat.time) }
                internet.add(bad: isBad)
            }
        }
        guard !times.isEmpty, times.allSatisfy({ $0.count >= Evidence.fewestBadReplies }),
              let first = times.compactMap(\.first).max(), let last = times.compactMap(\.last).min(), first <= last
        else { return nil }
        self.first = first
        self.last = last
    }

    func areWorse(than usual: Usual) -> Bool {
        usual.internet.total < internet.total || internet.isWorse(than: usual.internet, chance: Evidence.chanceToCallInternetBad)
    }
}
