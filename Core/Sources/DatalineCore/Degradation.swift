import Foundation

struct Degradation: Sendable {
    var end: Date
    var quietBeats = 0
    private(set) var culprit = Culprit.undetermined(.notEnoughEvidence)

    private let onCable: Bool
    private var evidence: Evidence
    private var sinceProblem: [GradedBeat] = []
    private var readingsBeforeDrop: [WiFiReading]
    private var droppedBeats = 0
    private var badTimes: [Date] = []

    init(usual: Usual, before lead: [Beat], poor: PoorSpell, onCable: Bool) {
        end = poor.last
        self.onCable = onCable
        evidence = Evidence(.degraded, troubles: poor.troubles, usual: usual, before: lead.suffix(CallWatch.windowBeats))
        readingsBeforeDrop = lead.compactMap(\.link.reading).suffix(CallWatch.silentBeatsToOpen)
    }

    mutating func judge() {
        culprit = droppedBeats > evidence.wholeBadBeats
            ? .lostLink(after: readingsBeforeDrop, usual: evidence.usual, onCable: onCable)
            : .judge(evidence, onCable: onCable)
    }

    @discardableResult
    mutating func add(_ graded: GradedBeat) -> Bool {
        let beat = graded.beat
        guard beat.link.isJoined else {
            droppedBeats += 1
            badTimes.append(beat.time)
            return true
        }
        if droppedBeats == 0, let reading = beat.link.reading {
            readingsBeforeDrop = (readingsBeforeDrop + [reading]).suffix(CallWatch.silentBeatsToOpen)
        }
        sinceProblem.append(graded)
        guard graded.isBad else { return false }
        badTimes.append(beat.time)
        for graded in sinceProblem { evidence.add(graded.beat, isWhollyBad: graded.isWhollyBad) }
        sinceProblem = []
        return true
    }

    mutating func addAndJudge(_ graded: GradedBeat, poor: PoorSpell?) {
        if let poor { evidence.troubles.formUnion(poor.troubles) }
        if add(graded) { judge() }
    }

    func end(before outage: Date) -> Date? {
        let earlier = badTimes.filter { $0 < outage }
        return earlier.count < Evidence.fewestBadReplies ? nil : earlier.last
    }
}
