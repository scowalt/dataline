import Foundation

struct Outage: Sendable {
    private enum Link: Sendable {
        case notSeen
        case joined
        case vanished(since: Date)
        case left
    }

    private static let secondsGoneToBlameRouter = 30.0

    private(set) var recoveringSince: Date?
    private(set) var recoveredBeats = 0
    private(set) var culprit = Culprit.undetermined(.notEnoughEvidence)

    private let onCable: Bool
    private let startedClean: Bool
    private var evidence: Evidence
    private var link: Link
    private var lastReadings: [WiFiReading]

    init(usual: Usual, before lead: [Beat], duringTrouble: Bool, onCable: Bool) {
        self.onCable = onCable
        let recent = lead.suffix(CallWatch.windowBeats)
        startedClean = !duringTrouble && recent.count(where: \.internetSilent) <= 1
        evidence = Evidence(.outage, troubles: [.lost], usual: usual, before: Array(recent))
        link = lead.last?.link.isJoined == true ? .joined : .notSeen
        lastReadings = lead.compactMap(\.link.reading).suffix(CallWatch.silentBeatsToOpen)
    }

    mutating func recover(with beat: Beat, onSameNetwork isSameNetwork: Bool) {
        recoveringSince = recoveringSince ?? beat.time
        recoveredBeats += 1
        switch link {
        case .joined where isSameNetwork && beat.link.isJoined: evidence.add(beat, isWhollyBad: false)
        case .vanished: link = .left
        case .notSeen, .joined, .left: break
        }
    }

    mutating func relapse() {
        recoveringSince = nil
        recoveredBeats = 0
    }

    mutating func moveToAnotherNetwork() {
        link = .left
    }

    mutating func add(_ beat: Beat) {
        switch (link, beat.link) {
        case (.notSeen, .disconnected), (.notSeen, .off):
            culprit = onCable ? .router : .wifiOrRouter
        case (.notSeen, .wifi), (.notSeen, .wired), (.joined, .wifi), (.joined, .wired):
            link = .joined
            evidence.add(beat, isWhollyBad: true)
            if let reading = beat.link.reading { lastReadings = (lastReadings + [reading]).suffix(CallWatch.silentBeatsToOpen) }
            judge()
        case (.joined, .disconnected):
            loseLink()
            link = couldBeTheRouter ? .vanished(since: beat.time) : .left
        case (.joined, .off):
            loseLink()
            link = .left
        case (.vanished(let since), .disconnected):
            if beat.time.timeIntervalSince(since) >= Self.secondsGoneToBlameRouter { culprit = .router }
        case (.vanished, _):
            link = .left
        case (.left, _):
            break
        }
    }

    private mutating func loseLink() {
        let drop = Culprit.lostLink(after: lastReadings, usual: evidence.usual, onCable: onCable)
        if evidence.beats < CallWatch.silentBeatsToOpen || (evidence.beats < Evidence.fewestBadReplies && !evidence.routerAnswered) {
            culprit = drop
        } else if !culprit.isSettled, drop.isSettled, evidence.standing(.router) != .working {
            culprit = drop
        }
    }

    private var couldBeTheRouter: Bool {
        guard startedClean, let now = Usual.Radio(lastReadings), let usual = evidence.usual.radio, now.isSteady(comparedWith: usual) else { return false }
        return culprit == .wifiOrRouter || (!culprit.isSettled && evidence.beats < Evidence.fewestBadReplies)
    }

    private mutating func judge() {
        guard evidence.beats >= CallWatch.silentBeatsToOpen else { return }
        let later = Culprit.judge(evidence, onCable: onCable)
        switch (culprit, later) {
        case (.modemOrLine(homeBoxAnswered: true), _) where !evidence.homeBoxStayedUp:
            culprit = .modemOrLine(homeBoxAnswered: false)
        case (.modemOrLine, .modemOrLine):
            break
        default:
            if later.isSettled || !culprit.isSettled { culprit = later }
        }
    }
}
