import DatalineCore

extension Situation {
    private static let phoneHotspot: Set<String> = ["undetermined(phoneHotspot)"]

    private static var onPhone: Home {
        var home = Home.healthy
        home.signal = -40
        home.line.addedMs = 35
        home.line.queueOfEachPingMs = 8
        return home
    }

    private static func carrierPath(answering: Bool) -> PathMap { answering ? carrierHotspotPath : hotspotPath }

    private static func edge(_ answering: Bool) -> String { answering ? "carrier edge answers" : "carrier edge silent" }

    private static func weaken(_ home: inout Home, loss: Double, queueMs: Double, wholeSeconds: Bool) {
        if wholeSeconds { home.line.lossOfWholeSeconds = loss } else { home.line.lossOfEachPing = loss }
        home.line.queueOfEachPingMs = queueMs
    }

    private static func goodHotspot(answering: Bool) -> Situation {
        Situation(name: "Hotspot with good signal, \(edge(answering))", path: carrierPath(answering: answering), answer: .nothing(atLeast: 0.99)) { random in
            Plan(length: random.between(600...1200)) { _, _ in onPhone }
        }
    }

    private static func weakHotspot(answering: Bool) -> Situation {
        Situation(name: "Hotspot with weak signal, \(edge(answering))", path: carrierPath(answering: answering), answer: .named(phoneHotspot, atLeast: 0.9)) { random in
            let from = random.between(100...220)
            let trouble = from..<(from + random.between(90...200))
            let loss = random.between(0.12...0.45)
            let queue = random.between(40.0...150.0)
            let wholeSeconds = random.happens(0.5)
            return Plan(length: trouble.upperBound + 90, troubles: [Trouble(part: .phone, seconds: trouble)]) { second, _ in
                var home = onPhone
                if trouble.contains(second) { weaken(&home, loss: loss, queueMs: queue, wholeSeconds: wholeSeconds) }
                return home
            }
        }
    }

    private static func stallingHotspot(answering: Bool) -> Situation {
        Situation(name: "Hotspot that stalls again and again, \(edge(answering))", path: carrierPath(answering: answering), answer: .named(phoneHotspot, atLeast: 0.95)) { random in
            var stalls: [Range<Int>] = []
            var next = random.between(60...150)
            for _ in 0..<3 {
                let length = random.between(5...30)
                stalls.append(next..<(next + length))
                next += length + random.between(30...90)
            }
            let all = stalls
            return Plan(length: next + 60, troubles: all.map { Trouble(part: .phone, seconds: $0) }) { second, _ in
                var home = onPhone
                if all.contains(where: { $0.contains(second) }) { home.line = .dead }
                return home
            }
        }
    }

    private static func vanishingHotspot(_ seconds: Int, answering: Bool) -> Situation {
        Situation(name: "Hotspot vanishes for \(seconds) s, \(edge(answering))", path: carrierPath(answering: answering), answer: .named(phoneHotspot, atLeast: 0.95)) { random in
            let from = random.between(100...220)
            return Plan(length: from + seconds + 90, troubles: [Trouble(part: .phone, seconds: from..<(from + seconds))]) { second, _ in
                var home = onPhone
                home.joined = !(from..<(from + seconds)).contains(second)
                return home
            }
        }
    }

    private enum AfterTheMove {
        case stalls
        case vanishes
        case isWeak
        case homeLineCutAfterReturning
    }

    private static func homeHotspotHome(_ name: String, _ after: AfterTheMove, answering: Bool, answer: Answer) -> Situation {
        Situation(name: "\(name), \(edge(answering))", path: modemPath, answer: answer) { random in
            let from = random.between(100...220)
            let off = from + random.between(20...50)
            let on = off + random.between(3...8)
            let trouble = on + random.between(40...100)
            let length = after == .vanishes ? 30 : after == .isWeak ? random.between(90...150) : 12
            let back = trouble + length + random.between(40...80)
            let home = back + 3
            let cut = home + random.between(90...150)
            let loss = random.between(0.12...0.45)
            let wholeSeconds = random.happens(0.5)
            let hotspot = carrierPath(answering: answering)
            var troubles = [Trouble(part: .provider, seconds: from..<on)]
            if after != .homeLineCutAfterReturning { troubles.append(Trouble(part: .phone, seconds: trouble..<(trouble + length))) }
            if after == .homeLineCutAfterReturning { troubles.append(Trouble(part: .line, seconds: cut..<(cut + 60))) }
            let end = after == .homeLineCutAfterReturning ? cut + 150 : home + 90
            return Plan(length: end, troubles: troubles, moves: [on: hotspot, home: modemPath]) { second, _ in
                var now = Home.healthy
                switch second {
                case ..<off:
                    if second >= from { now.provider = .dead }
                case off..<on:
                    now.joined = false
                case on..<back:
                    now = onPhone
                    if (trouble..<(trouble + length)).contains(second) {
                        switch after {
                        case .stalls: now.line = .dead
                        case .vanishes: now.joined = false
                        case .isWeak: weaken(&now, loss: loss, queueMs: 100, wholeSeconds: wholeSeconds)
                        case .homeLineCutAfterReturning: break
                        }
                    }
                case back..<home:
                    now.joined = false
                default:
                    if after == .homeLineCutAfterReturning, (cut..<(cut + 60)).contains(second) { now.line = .dead }
                }
                return now
            }
        }
    }

    private static func slowHomeThenSlowHotspot(answering: Bool) -> Situation {
        Situation(name: "Slow at home, then a weak hotspot, \(edge(answering))", path: modemPath, answer: .named(["modemOrLine(true)", "undetermined(phoneHotspot)"], atLeast: 0.9)) { random in
            let from = random.between(150...220)
            let off = from + random.between(60...100)
            let on = off + random.between(1...12)
            let end = on + random.between(120...200)
            let loss = random.between(0.2...0.45)
            return Plan(length: end + 90, troubles: [Trouble(part: .line, seconds: from..<off), Trouble(part: .phone, seconds: on..<end)], moves: [on: carrierPath(answering: answering)]) { second, _ in
                var home = Home.healthy
                if second >= on {
                    home = onPhone
                    if second < end { weaken(&home, loss: loss, queueMs: 120, wholeSeconds: false) }
                } else if second >= off {
                    home.joined = false
                } else if second >= from {
                    home.line.queueMs = 280
                    home.line.lossOfEachPing = 0.05
                }
                return home
            }
        }
    }

    static let onHotspots: [Situation] = [true, false].flatMap { answering in
        [goodHotspot(answering: answering), weakHotspot(answering: answering), stallingHotspot(answering: answering)]
            + [5, 30, 90].map { vanishingHotspot($0, answering: answering) }
    }

    static let movingToHotspots: [Situation] = [true, false].flatMap { answering in
        [
            homeHotspotHome("Provider outage, hotspot that then stalls for 12 s, home again", .stalls, answering: answering, answer: .named(["isp"], atLeast: 0.9)),
            homeHotspotHome("Provider outage, hotspot that then vanishes for 30 s, home again", .vanishes, answering: answering, answer: .named(["isp"], atLeast: 0.75)),
            homeHotspotHome("Provider outage, weak hotspot, home again", .isWeak, answering: answering, answer: .named(["isp", "undetermined(phoneHotspot)"], atLeast: 0.9)),
            homeHotspotHome("Provider outage, hotspot, home again and the line is cut", .homeLineCutAfterReturning, answering: answering, answer: .named(["modemOrLine(true)", "isp"], atLeast: 0.9)),
            slowHomeThenSlowHotspot(answering: answering),
        ]
    }

    private static let downHomePath = PathMap(router: "192.168.1.1", homeBox: nil, ispEdge: nil, internet: ["1.1.1.1", "8.8.8.8"])

    private enum Phone {
        case fine
        case stalls
        case isSlow
    }

    private struct Visit {
        var leaves: Range<Int>
        var returns: Range<Int>
    }

    private static func visit(leaving: Int, gap: Int, staying: Int, returnGap: Int) -> Visit {
        let joined = leaving + gap
        return Visit(leaves: leaving..<joined, returns: (joined + staying)..<(joined + staying + returnGap))
    }

    private static func home(now second: Int, visits: [Visit], homeIsDown: Range<Int>, phoneTrouble: [(Range<Int>, Phone)], loss: Double) -> Home {
        if visits.contains(where: { $0.leaves.contains(second) || $0.returns.contains(second) }) {
            var home = Home.healthy
            home.joined = false
            return home
        }
        guard visits.contains(where: { ($0.leaves.upperBound..<$0.returns.lowerBound).contains(second) }) else {
            var home = Home.healthy
            if homeIsDown.contains(second) { home.provider = .dead }
            return home
        }
        var home = onPhone
        for (seconds, trouble) in phoneTrouble where seconds.contains(second) {
            switch trouble {
            case .fine: break
            case .stalls: home.line = .dead
            case .isSlow: weaken(&home, loss: loss, queueMs: 120, wholeSeconds: false)
            }
        }
        return home
    }

    private static func moves(_ visits: [Visit], homeIsDown: Range<Int>) -> [Int: PathMap] {
        var moves: [Int: PathMap] = [:]
        for visit in visits {
            moves[visit.leaves.upperBound] = carrierHotspotPath
            moves[visit.returns.upperBound] = homeIsDown.contains(visit.returns.upperBound) ? downHomePath : modemPath
        }
        return moves
    }

    private enum Return {
        case tooSoon
        case afterTheStall
        case toAWorkingHome
        case recoveringAfter(Int)
    }

    private static func goingBack(_ name: String, _ back: Return, answer: Answer) -> Situation {
        Situation(name: name, path: modemPath, answer: answer) { random in
            let from = random.between(100...220)
            let leaving = from + random.between(20...50)
            let gap = random.between(3...8)
            let staying = random.between(40...90)
            let returnGap = random.between(1...12)
            let visit = visit(leaving: leaving, gap: gap, staying: staying, returnGap: returnGap)
            let arrives = visit.returns.upperBound
            let recovers = switch back {
            case .tooSoon, .afterTheStall: arrives + random.between(60...300)
            case .toAWorkingHome: visit.returns.lowerBound - random.between(5...20)
            case .recoveringAfter(let seconds): arrives + seconds
            }
            var stall = visit.returns.lowerBound..<visit.returns.lowerBound
            if case .afterTheStall = back { stall = (visit.returns.lowerBound - random.between(8...30))..<visit.returns.lowerBound }
            let down = from..<recovers
            var troubles = [Trouble(part: .provider, seconds: down)]
            if !stall.isEmpty { troubles.append(Trouble(part: .phone, seconds: stall)) }
            let phone = stall.isEmpty ? [] : [(stall, Phone.stalls)]
            return Plan(length: max(recovers, arrives) + 90, troubles: troubles, moves: moves([visit], homeIsDown: down)) { second, _ in
                home(now: second, visits: [visit], homeIsDown: down, phoneTrouble: phone, loss: 0)
            }
        }
    }

    private static let slowHotspotThenADownHome = Situation(name: "Slow hotspot, then back to a home that is down", path: carrierHotspotPath, answer: .named(["undetermined(notEnoughEvidence)", "undetermined(phoneHotspot)"], atLeast: 0.95)) { random in
        let slow = random.between(120...180)..<random.between(300...360)
        let back = slow.upperBound..<(slow.upperBound + random.between(1...12))
        let down = back.lowerBound..<(back.upperBound + random.between(60...200))
        let loss = random.between(0.2...0.45)
        return Plan(length: down.upperBound + 90, troubles: [Trouble(part: .phone, seconds: slow), Trouble(part: .provider, seconds: down)], moves: [back.upperBound: downHomePath]) { second, _ in
            if back.contains(second) {
                var home = Home.healthy
                home.joined = false
                return home
            }
            if second >= back.upperBound {
                var home = Home.healthy
                if down.contains(second) { home.provider = .dead }
                return home
            }
            var home = onPhone
            if slow.contains(second) { weaken(&home, loss: loss, queueMs: 120, wholeSeconds: false) }
            return home
        }
    }

    private static let startingOnTheHotspot = Situation(name: "Call starts on the hotspot, then a home that is down", path: carrierHotspotPath, answer: .named(["undetermined(notEnoughEvidence)"], atLeast: 0.95)) { random in
        let leaving = random.between(60...200)
        let back = leaving..<(leaving + random.between(1...12))
        let down = back.lowerBound..<(back.upperBound + random.between(60...300))
        return Plan(length: down.upperBound + 90, troubles: [Trouble(part: .provider, seconds: down)], moves: [back.upperBound: downHomePath]) { second, _ in
            if second >= back.upperBound {
                var home = Home.healthy
                if down.contains(second) { home.provider = .dead }
                return home
            }
            var home = onPhone
            home.joined = !back.contains(second)
            return home
        }
    }

    private static let toAndFro = Situation(name: "Home, hotspot, a home still down, hotspot again", path: modemPath, answer: .named(["isp", "undetermined(notEnoughEvidence)"], atLeast: 0.95)) { random in
        let from = random.between(100...220)
        let first = visit(leaving: from + random.between(20...50), gap: random.between(3...8), staying: random.between(40...90), returnGap: random.between(1...12))
        let second = visit(leaving: first.returns.upperBound + random.between(20...90), gap: random.between(3...8), staying: random.between(60...120), returnGap: 3)
        let down = from..<(second.returns.upperBound + 200)
        let stall = (first.returns.lowerBound - random.between(8...25))..<first.returns.lowerBound
        let visits = [first, second]
        return Plan(length: second.returns.lowerBound, troubles: [Trouble(part: .provider, seconds: down), Trouble(part: .phone, seconds: stall)], moves: moves(visits, homeIsDown: down)) { moment, _ in
            home(now: moment, visits: visits, homeIsDown: down, phoneTrouble: [(stall, .stalls)], loss: 0)
        }
    }

    static let goingHome: [Situation] = [
        goingBack("Back too soon to a home that is down", .tooSoon, answer: .named(["undetermined(notEnoughEvidence)"], atLeast: 0.95)),
        goingBack("Back to a down home after the hotspot stalls", .afterTheStall, answer: .named(["undetermined(notEnoughEvidence)"], atLeast: 0.95)),
        goingBack("Back to a home that works", .toAWorkingHome, answer: .named(["isp"], atLeast: 0.95)),
        goingBack("Back to a home that recovers after 10 s", .recoveringAfter(10), answer: .named(["isp", "undetermined(notEnoughEvidence)"], atLeast: 0.95)),
        goingBack("Back to a home that recovers after 60 s", .recoveringAfter(60), answer: .named(["isp", "undetermined(notEnoughEvidence)"], atLeast: 0.95)),
        slowHotspotThenADownHome,
        startingOnTheHotspot,
        toAndFro,
    ]

    static let pulledCables: [Situation] = [
        Situation(name: "Cable pulled, Wi-Fi joins 2 to 7 s later", path: modemPath, answer: .named(["router"], atLeast: 0.75)) { random in
            let from = random.between(100...220)
            let join = from + random.between(2...7)
            let working = join + random.between(0...2)
            return Plan(length: working + 120, troubles: [Trouble(part: .router, seconds: from..<working)]) { second, _ in
                var home = Home.healthy
                if second < join {
                    home.wired = true
                    home.joined = second < from
                } else if second < working {
                    home.router = .dead
                }
                return home
            }
        },
    ]
}
