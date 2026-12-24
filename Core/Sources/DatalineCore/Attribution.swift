extension Culprit {
    static func judge(_ evidence: Evidence, onCable: Bool, routerIsGone: Bool = false) -> Culprit {
        if evidence.kind == .outage, !evidence.usual.answered(.internet) { return .undetermined(.notEnoughEvidence) }
        let router = evidence.standing(.router)
        let homeBox = evidence.standing(.homeBox)
        let ispEdge = evidence.standing(.ispEdge)

        guard [router, homeBox, ispEdge].contains(.working) else {
            switch router {
            case .failing: return atRouter(evidence, onCable: onCable, routerIsGone: routerIsGone)
            case .neverAnswered where evidence.usual.answered(.internet): return .undetermined(.routerNeverAnswered)
            case .neverAnswered, .undecided, .working: return .undetermined(.notEnoughEvidence)
            }
        }
        let nearer: [Leg] = ispEdge == .working ? [.router, .homeBox] : [.router]
        if nearer.contains(where: evidence.hasUnexplainedTrouble) { return .undetermined(.notEnoughEvidence) }
        if evidence.throughVPN { return .undetermined(.vpn) }
        switch (homeBox, ispEdge) {
        case (_, .working): return .isp
        case (.failing, _): return .modemOrLine(homeBoxAnswered: false)
        case (.working, .failing): return .modemOrLine(homeBoxAnswered: evidence.homeBoxStayedUp)
        case (_, .failing): return .modemOrLine(homeBoxAnswered: nil)
        case (_, .undecided), (_, .neverAnswered): return .undetermined(.ispEdgeUnknown)
        }
    }

    static func lostLink(after readings: [WiFiReading], usual: Usual, onCable: Bool) -> Culprit {
        if onCable { return .router }
        guard let now = Usual.Radio(readings), let then = usual.radio else { return .wifiOrRouter }
        return now.changed(from: then) ? .wifi : .wifiOrRouter
    }

    private static func atRouter(_ evidence: Evidence, onCable: Bool, routerIsGone: Bool) -> Culprit {
        if onCable { return .router }
        if evidence.radioChanged || (evidence.routerAnswered && evidence.radioIsPoor) { return .wifi }
        return routerIsGone ? .router : .wifiOrRouter
    }

    var isSettled: Bool {
        switch self {
        case .wifi, .router, .modemOrLine, .isp: true
        case .wifiOrRouter, .undetermined: false
        }
    }
}
