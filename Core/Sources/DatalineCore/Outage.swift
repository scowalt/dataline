import Foundation

struct Outage: Sendable {
    private enum Link: Sendable {
        case notSeen
        case joined
        case lost
    }

    private static let joinedBeatsToCallRouterGone = 6
    private static let silentBeatsToCallRouterGone = 12

    private(set) var recoveringSince: Date?
    private(set) var recoveredBeats = 0
    private(set) var culprit = Culprit.undetermined(.noHealthyBaseline)

    private let onCable: Bool
    private var isUnbroken: Bool
    private var evidence: Evidence
    private var link: Link
    private var isDecided = false
    private var lastReadings: [WiFiReading]
    private var silentBeats = 0

    init(usual: Usual, before lead: [Beat], duringTrouble: Bool, onCable: Bool) {
        self.onCable = onCable
        let recent = lead.suffix(CallWatch.windowBeats)
        isUnbroken = !duringTrouble && recent.count(where: \.internetSilent) <= 1
        evidence = Evidence(.outage, usual: usual, before: Array(recent))
        link = (lead.last?.link ?? .disconnected) == .disconnected ? .notSeen : .joined
        lastReadings = lead.compactMap(\.link.reading).suffix(CallWatch.silentBeatsToOpen)
    }

    mutating func recover(with beat: Beat, onSameNetwork isSameNetwork: Bool) {
        recoveringSince = recoveringSince ?? beat.time
        recoveredBeats += 1
        isUnbroken = false
        if isSameNetwork, link == .joined, beat.link != .disconnected { evidence.add(beat) }
    }

    mutating func relapse() {
        recoveringSince = nil
        recoveredBeats = 0
    }

    mutating func add(_ beat: Beat) {
        silentBeats += 1
        switch (link, beat.link) {
        case (.notSeen, .disconnected):
            culprit = onCable ? .router : .wifiOrRouter
            return
        case (.joined, .disconnected):
            link = .lost
            let drop = Culprit.lostLink(after: lastReadings, usual: evidence.usual, onCable: onCable)
            if evidence.beats < CallWatch.silentBeatsToOpen || (evidence.beats < Evidence.fewestBadReplies && !evidence.routerAnswered) {
                culprit = drop
                isDecided = true
            } else if !culprit.isSettled, drop.isSettled, evidence.standing(.router) != .working {
                culprit = drop
                isDecided = true
            }
        case (.lost, _):
            break
        case (_, .wifi), (_, .wired):
            link = .joined
            evidence.add(beat)
            if let reading = beat.link.reading { lastReadings = (lastReadings + [reading]).suffix(CallWatch.silentBeatsToOpen) }
        }
        guard !isDecided, evidence.beats >= CallWatch.silentBeatsToOpen else { return }
        let later = Culprit.judge(evidence, onCable: onCable, routerIsGone: routerIsGone)
        switch (culprit, later) {
        case (.modemOrLine(homeBoxAnswered: true), _) where !evidence.homeBoxStayedUp:
            culprit = .modemOrLine(homeBoxAnswered: false)
        case (.modemOrLine, .modemOrLine):
            break
        default:
            if later.isSettled || !culprit.isSettled { culprit = later }
        }
    }

    private var routerIsGone: Bool {
        isUnbroken && !evidence.routerAnswered
            && evidence.beats >= Self.joinedBeatsToCallRouterGone
            && silentBeats >= Self.silentBeatsToCallRouterGone
    }
}
