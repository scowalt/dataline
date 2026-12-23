import Foundation

extension Culprit {
    static func outage(_ silent: [Beat], incident: [Beat], path: PathMap, onCable: Bool) -> Culprit {
        let cut = silent.firstIndex { $0.link == .disconnected } ?? silent.endIndex
        guard cut == silent.endIndex || cut >= CallWatch.silentBeatsToOpen else {
            return lostLink(at: silent[cut].time, in: incident, onCable: onCable)
        }
        return judge(Array(silent[..<cut]), path: path, onCable: onCable) { column in
            column.compactMap(\.self).count * 2 < column.count
        }
    }

    static func degraded(_ window: [Beat], path: PathMap, onCable: Bool) -> Culprit? {
        let connected = window.filter { $0.link != .disconnected }
        guard connected.count == window.count || CallWatch.internetIsPoor(connected) else { return nil }
        return judge(connected, path: path, onCable: onCable, isBad: CallWatch.isPoor)
    }

    static func lostLink(at time: Date, in beats: [Beat], onCable: Bool) -> Culprit {
        if onCable { return .router }
        let justBefore = beats.filter { $0.time < time && $0.link != .disconnected }.suffix(CallWatch.silentBeatsToOpen)
        return justBefore.count { $0.link.isWeak } * 2 > justBefore.count ? .wifi : .wifiOrRouter
    }

    private static func judge(_ beats: [Beat], path: PathMap, onCable: Bool, isBad: ([Double?]) -> Bool) -> Culprit {
        guard path.answeredWhileHealthy.contains(.internet) else { return .undetermined(.noHealthyBaseline) }

        let throughVPN = beats.contains { $0.route == .vpn }
        let evidence: [(leg: Leg, bad: Bool)] = Leg.allCases.compactMap { leg in
            guard path.answeredWhileHealthy.contains(leg), !(throughVPN && (leg == .homeBox || leg == .ispEdge)) else { return nil }
            let columns = beats.columns(of: leg)
            return columns.isEmpty ? nil : (leg, columns.allSatisfy(isBad))
        }
        let nearestBad = evidence.lastIndex { !$0.bad }.map { $0 + 1 } ?? 0
        guard nearestBad < evidence.count else { return .undetermined(.noHealthyBaseline) }

        let known = Set(evidence.map(\.leg))
        let routerUnknown = !known.contains(.router)
        switch evidence[nearestBad].leg {
        case .router:
            let weak = beats.count { $0.link.isWeak } * 2 > beats.count
            return weak ? .wifi : .router
        case .homeBox:
            return routerUnknown ? .undetermined(.routerNeverAnswered) : .modemOrLine(homeBoxAnswered: false)
        case .ispEdge:
            return routerUnknown ? .undetermined(.routerNeverAnswered) : .modemOrLine(homeBoxAnswered: known.contains(.homeBox) ? true : nil)
        case .internet:
            if throughVPN { return .undetermined(.vpn) }
            if known.contains(.ispEdge) { return .isp }
            return .undetermined(known.contains(.router) || known.contains(.homeBox) ? .ispEdgeUnknown : .routerNeverAnswered)
        }
    }
}

extension [Beat] {
    func columns(of leg: Leg) -> [[Double?]] {
        let targets = map { $0.replies(of: leg).count }.max() ?? 0
        return (0..<targets).compactMap { target in
            let column: [Double?] = compactMap { beat in
                let replies = beat.replies(of: leg)
                guard replies.indices.contains(target), replies[target] != .notProbed else { return nil }
                return .some(replies[target].milliseconds)
            }
            return column.isEmpty ? nil : column
        }
    }
}
