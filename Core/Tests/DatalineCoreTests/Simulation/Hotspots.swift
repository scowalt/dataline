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
