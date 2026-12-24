struct Evidence: Sendable {
    enum Standing: Sendable {
        case working
        case failing
        case undecided
        case neverAnswered
    }

    private struct Counts: Sendable {
        var onItsOwn: [Leg: BadCount] = [:]
        var whileInternetFine: [Leg: BadCount] = [:]
        var whileInternetBad: [Leg: BadCount] = [:]
        var internet = BadCount()
        var otherTargetToo = BadCount()
        var targets: [Int: Int] = [:]
    }

    static let fewestBadReplies = 5
    static let fewestUsualReplies = 30
    static let chanceToCallInternetBad = 0.001
    private static let chanceToCallFailing = 0.0001
    private static let chanceToCallWorkingInOutage = 0.0004
    private static let chanceToCallWorkingWhileDegraded = 0.0001
    private static let chanceToDoubt = 0.05
    private static let chanceToDoubtNearerLeg = 0.01
    private static let chanceToClearNearerLegs = 0.000001
    private static let shareAlreadyThere = 0.25
    private static let radioBeats = 60

    let usual: Usual
    let kind: Incident.Kind
    var troubles: Set<Usual.Trouble>
    private var ownBefore: [Usual.Trouble: [Leg: BadCount]] = [:]
    private var counts: [Usual.Trouble: Counts] = [:]
    private var badReadings: [WiFiReading] = []
    private(set) var beats = 0
    private(set) var wholeBadBeats = 0
    private(set) var throughVPN = false
    private(set) var routerAnswered = false
    private var homeBoxSilence = 0
    private var homeBoxWentQuiet = false

    init(_ kind: Incident.Kind, troubles: Set<Usual.Trouble>, usual: Usual, before lead: [Beat]) {
        self.kind = kind
        self.troubles = troubles
        self.usual = usual
        let lead = lead.filter(\.link.isJoined)
        if kind == .degraded {
            for trouble in Usual.Trouble.allCases where !Self.wasAlreadyThere(trouble, in: lead, usual: usual) { self.troubles.insert(trouble) }
        }
        for beat in lead {
            for trouble in Usual.Trouble.allCases {
                for leg in Leg.beforeInternet {
                    if let bad = usual.badOnItsOwn(trouble, leg, in: beat) {
                        ownBefore[trouble, default: [:]][leg, default: BadCount()].add(bad: bad)
                    }
                }
            }
        }
    }

    private static func wasAlreadyThere(_ trouble: Usual.Trouble, in lead: [Beat], usual: Usual) -> Bool {
        let bad = lead.count { usual.bad(trouble, .internet, in: $0).contains(true) }
        return Double(bad) > shareAlreadyThere * Double(lead.count)
    }

    mutating func add(_ beat: Beat, isWhollyBad: Bool) {
        beats += 1
        if beat.route == .vpn { throughVPN = true }
        if beat.router.milliseconds != nil { routerAnswered = true }
        homeBoxSilence = beat.homeBox == .silent ? homeBoxSilence + 1 : 0
        if homeBoxSilence >= CallWatch.silentBeatsToOpen { homeBoxWentQuiet = true }

        var internetBad = false
        for trouble in Usual.Trouble.allCases {
            var count = counts[trouble] ?? Counts()
            let targets = usual.bad(trouble, .internet, in: beat)
            let known = targets.compactMap(\.self)
            let badTargets = known.count(where: \.self)
            for (target, bad) in targets.enumerated() { count.targets[target, default: 0] += bad == true ? 1 : 0 }
            for bad in known { count.internet.add(bad: bad) }
            if badTargets > 0 {
                internetBad = true
                count.otherTargetToo = count.otherTargetToo + BadCount(bad: badTargets * (badTargets - 1), total: badTargets * (known.count - 1))
            }
            for leg in Leg.beforeInternet {
                if let bad = usual.badOnItsOwn(trouble, leg, in: beat) { count.onItsOwn[leg, default: BadCount()].add(bad: bad) }
                for case let bad? in usual.bad(trouble, leg, in: beat) {
                    if badTargets > 0 {
                        count.whileInternetBad[leg, default: BadCount()].add(bad: bad)
                    } else {
                        count.whileInternetFine[leg, default: BadCount()].add(bad: bad)
                    }
                }
            }
            counts[trouble] = count
        }
        if isWhollyBad { wholeBadBeats += 1 }
        guard internetBad else { return }
        if let reading = beat.link.reading {
            badReadings.append(reading)
            if badReadings.count > Self.radioBeats { badReadings.removeFirst() }
        }
    }

    private var chanceToCallWorking: Double {
        switch kind {
        case .outage: Self.chanceToCallWorkingInOutage
        case .degraded: Self.chanceToCallWorkingWhileDegraded
        }
    }

    var homeBoxStayedUp: Bool { !homeBoxWentQuiet }

    func standing(_ leg: Leg) -> Standing {
        guard usual.answered(leg) || answersNow(leg) else { return .neverAnswered }
        let views = judgedTroubles.map { standing(leg, $0) }
        let working = views.contains(.working)
        let failing = views.contains(.failing)
        return working == failing ? .undecided : working ? .working : .failing
    }

    func hasUnexplainedTrouble(_ leg: Leg) -> Bool {
        hasTroubleOfItsOwn(leg) && !Leg.beforeInternet.drop { $0 != leg }.dropFirst().contains(where: isWorkingBeyondDoubt)
    }

    private func isWorkingBeyondDoubt(_ leg: Leg) -> Bool {
        standing(leg) == .working && judgedTroubles.contains { trouble in
            !sharesTrouble(leg, trouble, exceptAtChance: Self.chanceToClearNearerLegs)
        }
    }

    private func sharesTrouble(_ leg: Leg, _ trouble: Usual.Trouble, exceptAtChance chance: Double) -> Bool {
        guard let count = counts[trouble] else { return true }
        let hurt = count.whileInternetBad[leg] ?? BadCount()
        let all = hurt + (count.whileInternetFine[leg] ?? BadCount())
        return !count.internet.isWorse(than: all, chance: chance) && !count.otherTargetToo.isWorse(than: hurt, chance: chance)
    }

    private func hasTroubleOfItsOwn(_ leg: Leg) -> Bool {
        judgedTroubles.contains { trouble in
            standing(leg, trouble) == .failing || isErratic(leg, trouble)
                || (counts[trouble]?.whileInternetBad[leg] ?? BadCount()).isWorse(than: usual.tally(trouble, leg), chance: Self.chanceToDoubtNearerLeg)
        }
    }

    private func isErratic(_ leg: Leg, _ trouble: Usual.Trouble) -> Bool {
        let isKnown = usual.tally(trouble, leg).total >= Self.fewestUsualReplies
        let usually = isKnown ? usual.ownTally(trouble, leg) : BadCount(bad: 0, total: kind == .outage ? Self.fewestUsualReplies : CallWatch.windowBeats)
        return [ownBefore[trouble]?[leg], counts[trouble]?.onItsOwn[leg]].compactMap(\.self).contains { own in
            own.isWorse(than: usually, chance: Self.chanceToDoubt)
        }
    }

    private func answersNow(_ leg: Leg) -> Bool {
        let count = counts[.lost]
        let seen = (count?.whileInternetFine[leg] ?? BadCount()) + (count?.whileInternetBad[leg] ?? BadCount())
        return seen.bad < seen.total
    }

    private var judgedTroubles: [Usual.Trouble] {
        switch kind {
        case .outage:
            Array(troubles)
        case .degraded:
            troubles.filter { (trouble: Usual.Trouble) -> Bool in
                guard let count = counts[trouble], let fewest = count.targets.values.min(), fewest >= Self.fewestBadReplies,
                      Double(count.internet.bad) * 100 > CallGrade.poorLossPercent * Double(count.internet.total) else { return false }
                return usual.tally(trouble, .internet).total < Self.fewestUsualReplies
                    || count.internet.isWorse(than: usual.tally(trouble, .internet), chance: Self.chanceToCallInternetBad)
            }
        }
    }

    private func standing(_ leg: Leg, _ trouble: Usual.Trouble) -> Standing {
        guard let count = counts[trouble] else { return .undecided }
        let fine = count.whileInternetFine[leg] ?? BadCount()
        let hurt = count.whileInternetBad[leg] ?? BadCount()
        let known = usual.tally(trouble, leg).total >= Self.fewestUsualReplies
        let usually = known ? usual.tally(trouble, leg) : fine

        let isErratic = isErratic(leg, trouble)
        let isWorse = hurt.bad >= Self.fewestBadReplies && hurt.isWorse(than: usually, chance: Self.chanceToCallFailing)
        if !sharesTrouble(leg, trouble, exceptAtChance: chanceToCallWorking) { return isErratic || isWorse ? .undecided : .working }
        guard isWorse, sharesTrouble(leg, trouble, exceptAtChance: Self.chanceToDoubt) else { return .undecided }
        if kind == .outage, hurt.bad <= 2 * usual.longestSilence(leg) { return .undecided }
        if leg != .router, isErratic || (hurt.total - hurt.bad) * 10 > hurt.total { return .undecided }
        return .failing
    }

    var radioChanged: Bool {
        guard let now = Usual.Radio(badReadings), let then = usual.radio else { return false }
        return now.changed(from: then)
    }

    var radioIsPoor: Bool {
        guard let now = Usual.Radio(badReadings) else { return false }
        return now.isPoor(comparedWith: usual.radio)
    }
}

extension Leg {
    static let beforeInternet: [Leg] = [.router, .homeBox, .ispEdge]
}
