import DatalineCore

extension Situation {
    private static func steady(
        _ name: String,
        path: PathMap = plainPath,
        blame part: Part?,
        lasting: ClosedRange<Int> = 60...120,
        answer: Answer,
        always: @escaping @Sendable (inout Home) -> Void = { _ in },
        during: @escaping @Sendable (inout Home, inout SeededGenerator) -> (@Sendable (inout Home, Int) -> Void)
    ) -> Situation {
        Situation(name: name, path: path, answer: answer) { random in
            let from = random.between(100...220)
            let trouble = from..<(from + random.between(lasting))
            var usual = Home.healthy
            always(&usual)
            let before = usual
            let change = during(&usual, &random)
            let changed = usual
            return Plan(length: trouble.upperBound + 90, troubles: part.map { [Trouble(part: $0, seconds: trouble)] } ?? []) { second, _ in
                guard trouble.contains(second) else { return before }
                var home = changed
                change(&home, second - trouble.lowerBound)
                return home
            }
        }
    }

    private static let modemOnly: Set<String> = ["modemOrLine(false)"]
    private static let lineWithModem: Set<String> = ["modemOrLine(true)"]
    private static let lineWithoutModem: Set<String> = ["modemOrLine(nil)"]
    private static let none: @Sendable (inout Home, Int) -> Void = { _, _ in }

    private static func overloadedRouter(_ name: String, signal: Double) -> Situation {
        steady(name, path: modemPath, blame: .router, answer: .named(["wifiOrRouter"], atLeast: 0.95), always: { $0.signal = signal }) { home, random in
            home.router.lossOfWholeSeconds = random.between(0.05...0.2)
            home.router.lossOfEachPing = random.between(0.05...0.2)
            home.router.queueMs = random.between(50...200)
            return none
        }
    }

    static let routerFaults: [Situation] = [
        steady("Router reboot, Wi-Fi gone after 1 s", blame: .router, answer: .named(["router"], atLeast: 0.9)) { home, _ in
            home.router = .dead
            return { home, second in home.joined = second < 1 }
        },
        steady("Router reboot, link held 6 s", blame: .router, answer: .named(["router"], atLeast: 0.9)) { home, _ in
            home.router = .dead
            return { home, second in home.joined = second < 6 }
        },
        steady("Router reboot, link held, link rate falls because nothing is acknowledged", blame: .router, answer: .named(["router"], atLeast: 0.9)) { home, _ in
            home.router = .dead
            home.linkRate = 20
            return { home, second in home.joined = second < 6 }
        },
        steady("Router stops, Wi-Fi from another box stays", blame: .router, answer: .named(["wifiOrRouter"], atLeast: 0.95)) { home, _ in
            home.router = .dead
            return none
        },
        steady("Router reboot on a signal that was always weak", blame: .router, answer: .named(["wifiOrRouter"], atLeast: 0.95), always: { $0.signal = -79 }) { home, random in
            home.router = .dead
            let held = random.between(1...8)
            return { home, second in home.joined = second < held }
        },
        steady("Router reboot on a cable", blame: .router, answer: .named(["router"], atLeast: 0.95), always: { $0.wired = true }) { home, _ in
            home.router = .dead
            return none
        },
        steady("Router restart on a cable, it answers again 30 s before the internet does", path: modemPath, blame: .router, answer: .named(["router"], atLeast: 0.95), always: { $0.wired = true }) { home, random in
            home.router = .dead
            let answersAgain = random.between(25...40)
            return { home, second in
                guard second >= answersAgain else { return }
                home.router = Segment()
                home.line = .dead
            }
        },
        steady("Router restart, its internet side stops 1 to 4 s before its Wi-Fi", path: modemPath, blame: .router, answer: .named(["router"], atLeast: 0.35)) { home, random in
            home.line = .dead
            let stopped = random.between(1...4)
            let gone = stopped + random.between(0...6)
            return { home, second in
                if second >= stopped { home.router = .dead }
                home.joined = second < gone
            }
        },
        overloadedRouter("Router overloaded, drops and delays everything", signal: -50),
        overloadedRouter("Router overloaded on a signal that was always weak", signal: -79),
    ]

    private static func walkOut(_ name: String, eachPingAlone: Bool, answer: Answer) -> Situation {
        Situation(name: name, path: modemPath, answer: answer) { random in
            let from = random.between(100...220)
            let fade = random.between(15...40)
            let gone = from + fade
            let back = gone + random.between(30...90)
            return Plan(length: back + 90, troubles: [Trouble(part: .wifi, seconds: from..<back)]) { second, _ in
                var home = Home.healthy
                guard (from..<back).contains(second) else { return home }
                home.joined = second < gone
                let faded = Double(second - from) / Double(fade)
                home.signal = -50 - 38 * faded
                home.linkRate = 866 * max(0.03, 1 - faded)
                let loss = max(0, (faded - 0.5) * 1.6)
                if eachPingAlone { home.air.lossOfEachPing = loss } else { home.air.lossOfWholeSeconds = loss }
                home.air.queueOfEachPingMs = 60 * faded
                return home
            }
        }
    }

    private static func interference(_ name: String, visible: Bool, eachPingAlone: Bool, worst: Double = 0.45, answer: Answer) -> Situation {
        steady(name, path: modemPath, blame: .wifi, answer: answer) { home, random in
            let loss = random.between(0.1...worst)
            if eachPingAlone { home.air.lossOfEachPing = loss } else { home.air.lossOfWholeSeconds = loss }
            home.air.queueOfEachPingMs = random.between(20...150)
            if visible {
                home.noise = random.between(-78 ... -65)
                home.linkRate = random.between(29...150)
            }
            return none
        }
    }

    private static func weakAllCall(_ name: String, eachPingAlone: Bool, answer: Answer) -> Situation {
        Situation(name: name, path: modemPath, answer: answer) { random in
            let loss = random.between(0.12...0.4)
            let length = random.between(200...400)
            return Plan(length: length, troubles: [Trouble(part: .wifi, seconds: 0..<length)]) { _, _ in
                var home = Home.healthy
                home.signal = -82
                home.linkRate = 60
                if eachPingAlone { home.air.lossOfEachPing = loss } else { home.air.lossOfWholeSeconds = loss }
                return home
            }
        }
    }

    static let wifiFaults: [Situation] = [
        walkOut("Walk out of range, bad seconds lose every ping", eachPingAlone: false, answer: .named(["wifi"], atLeast: 0.95)),
        walkOut("Walk out of range, each ping lost on its own", eachPingAlone: true, answer: .named(["wifi"], atLeast: 0.9)),
        interference("Interference, noise and link rate show it", visible: true, eachPingAlone: false, answer: .named(["wifi"], atLeast: 0.95)),
        interference("Interference, noise and link rate show it, each ping lost on its own", visible: true, eachPingAlone: true, answer: .named(["wifi"], atLeast: 0.85)),
        interference("Interference, nothing shows it", visible: false, eachPingAlone: false, answer: .named(["wifiOrRouter"], atLeast: 0.95)),
        interference("Interference, nothing shows it, each ping lost on its own", visible: false, eachPingAlone: true, answer: .named(["wifiOrRouter"], atLeast: 0.85)),
        interference("Heavy interference, nothing shows it, each ping lost on its own", visible: false, eachPingAlone: true, worst: 0.8, answer: .named(["wifiOrRouter"], atLeast: 0.8)),
        steady("Weak Wi-Fi, each ping lost on its own", path: modemPath, blame: .wifi, answer: .named(["wifi"], atLeast: 0.8)) { home, random in
            home.signal = random.between(-86 ... -79)
            home.linkRate = random.between(30...120)
            home.air.lossOfEachPing = random.between(0.1...0.5)
            home.air.queueOfEachPingMs = random.between(5...80)
            return none
        },
        weakAllCall("Weak Wi-Fi for the whole call, bad seconds lose every ping", eachPingAlone: false, answer: .named(["wifi", "wifiOrRouter"], atLeast: 0.9)),
        weakAllCall("Weak Wi-Fi for the whole call, each ping lost on its own", eachPingAlone: true, answer: .named(["undetermined(notEnoughEvidence)", "wifi"], atLeast: 0.95)),
        Situation(name: "Wi-Fi drops for 1 or 2 s, again and again", answer: .named(["wifiOrRouter"], atLeast: 0.95)) { random in
            let from = random.between(100...220)
            let spacing = random.between(8...14)
            let trouble = from..<(from + 100)
            return Plan(length: trouble.upperBound + 90, troubles: [Trouble(part: .wifi, seconds: trouble)]) { second, random in
                var home = Home.healthy
                if trouble.contains(second) { home.joined = (second - from) % spacing >= random.between(1...2) }
                return home
            }
        },
    ]

    private static func modemReboot(_ name: String, path: PathMap, answer: Answer, always: @escaping @Sendable (inout Home) -> Void = { _ in }) -> Situation {
        steady(name, path: path, blame: .modem, lasting: 90...150, answer: answer, always: always) { home, random in
            home.modem = .dead
            home.line = .dead
            let pageBack = random.between(30...60)
            return { home, second in if second >= pageBack { home.modem = Segment() } }
        }
    }

    static let modemAndLineFaults: [Situation] = [
        modemReboot("Modem reboot, page reachable", path: modemPath, answer: .named(modemOnly, atLeast: 0.95)),
        modemReboot("Modem reboot, no page", path: plainPath, answer: .named(lineWithoutModem, atLeast: 0.95)),
        modemReboot("Router ignores pings, modem reboot", path: plainPath, answer: .named(["undetermined(routerNeverAnswered)"], atLeast: 0.95), always: { $0.routerReplies.answers = 0 }),
        modemReboot("Provider edge answers 40%, modem reboot", path: plainPath, answer: .named(["modemOrLine(nil)"], atLeast: 0.95), always: { $0.edgeReplies.answers = 0.4 }),
        modemReboot("Provider edge never answers, modem reboot, page reachable", path: modemPath, answer: .named(modemOnly, atLeast: 0.9), always: { $0.edgeReplies.answers = 0 }),
        modemReboot("Provider edge never answers, modem reboot, no page", path: plainPath, answer: .named(["undetermined(ispEdgeUnknown)"], atLeast: 0.95), always: { $0.edgeReplies.answers = 0 }),
        steady("Line cut", path: modemPath, blame: .line, answer: .named(lineWithModem, atLeast: 0.95)) { home, _ in
            home.line = .dead
            return none
        },
        steady("Line cut for 6 to 10 s", path: modemPath, blame: .line, lasting: 6...10, answer: .named(lineWithModem, atLeast: 0.9)) { home, _ in
            home.line = .dead
            return none
        },
        steady("Upload fills the line", path: modemPath, blame: .line, answer: .named(lineWithModem, atLeast: 0.9)) { home, random in
            home.line.queueMs = random.between(150...350)
            home.line.lossOfEachPing = random.between(0.02...0.1)
            return none
        },
        steady("Upload fills the line, the busy router answers slowly", path: modemPath, blame: .line, answer: .named(["modemOrLine(true)"], atLeast: 0.9)) { home, random in
            home.line.queueMs = random.between(150...350)
            home.line.lossOfEachPing = random.between(0.02...0.1)
            home.routerReplies.slownessMs = random.between(20...150)
            return none
        },
        steady("Line drops whole seconds", path: modemPath, blame: .line, answer: .named(lineWithModem, atLeast: 0.7)) { home, random in
            home.line.lossOfWholeSeconds = random.between(0.12...0.35)
            return none
        },
        steady("Line loses each ping on its own", path: modemPath, blame: .line, answer: .named(["undetermined(ispEdgeUnknown)", "modemOrLine(true)"], atLeast: 0.85)) { home, random in
            home.line.lossOfEachPing = random.between(0.12...0.5)
            return none
        },
    ]

    private static func providerOutage(_ name: String, path: PathMap = plainPath, part: Part = .provider, answer: Answer = .named(["isp"], atLeast: 0.95), lasting: ClosedRange<Int> = 60...120, always: @escaping @Sendable (inout Home) -> Void = { _ in }) -> Situation {
        steady(name, path: path, blame: part, lasting: lasting, answer: answer, always: always) { home, _ in
            home.provider = .dead
            return none
        }
    }

    private static func providerLoss(_ name: String, path: PathMap = modemPath, answer: Answer, eachPingAlone: Bool = false, always: @escaping @Sendable (inout Home) -> Void = { _ in }, edge: @escaping @Sendable (inout Home, inout SeededGenerator) -> Void = { _, _ in }) -> Situation {
        steady(name, path: path, blame: .provider, lasting: 80...140, answer: answer, always: always) { home, random in
            let loss = random.between(0.12...0.3)
            if eachPingAlone { home.provider.lossOfEachPing = loss } else { home.provider.lossOfWholeSeconds = loss }
            edge(&home, &random)
            return none
        }
    }

    private static func providerOutageWithWiFiChange(_ name: String, edgeDown: Bool, hotspot: Bool) -> Situation {
        Situation(name: name, path: modemPath, answer: .named(edgeDown ? lineWithModem : ["isp"], atLeast: 0.95)) { random in
            let from = random.between(100...220)
            let off = from + random.between(10...40)
            let on = off + random.between(5...20)
            let end = hotspot ? on : on + random.between(40...100)
            let part = edgeDown ? Part.providerFirstMachine : .provider
            return Plan(length: end + 90, troubles: [Trouble(part: part, seconds: from..<end)], moves: hotspot ? [on: hotspotPath] : [:]) { second, _ in
                var home = Home.healthy
                if (from..<end).contains(second) {
                    home.provider = .dead
                    if edgeDown { home.edge = .dead }
                }
                home.joined = !(off..<on).contains(second)
                return home
            }
        }
    }

    static let providerFaults: [Situation] = [
        providerOutage("Provider outage", path: modemPath),
        providerOutage("Provider outage for 6 to 10 s", path: modemPath, answer: .named(["isp"], atLeast: 0.9), lasting: 6...10),
        providerOutageWithWiFiChange("Provider outage, Wi-Fi off and on", edgeDown: false, hotspot: false),
        providerOutageWithWiFiChange("Provider outage, moves to a hotspot", edgeDown: false, hotspot: true),
        providerOutageWithWiFiChange("Provider's first machine down, Wi-Fi off and on", edgeDown: true, hotspot: false),
        providerOutageWithWiFiChange("Provider's first machine down, moves to a hotspot", edgeDown: true, hotspot: true),
        Situation(name: "Provider outage, then someone restarts the modem", path: modemPath, answer: .named(["isp"], atLeast: 0.95)) { random in
            let from = random.between(100...220)
            let restart = from + random.between(30...60)
            let end = restart + 120
            return Plan(length: end + 90, troubles: [Trouble(part: .provider, seconds: from..<end)]) { second, _ in
                var home = Home.healthy
                if (from..<end).contains(second) { home.provider = .dead }
                if (restart..<(restart + 80)).contains(second) { home.line = .dead }
                if (restart..<(restart + 40)).contains(second) { home.modem = .dead }
                return home
            }
        },
        Situation(name: "Two provider outages 20 s apart", answer: .named(["isp"], atLeast: 0.95)) { random in
            let from = random.between(100...220)
            let outages = [from..<(from + 30), (from + 50)..<(from + 80)]
            return Plan(length: from + 170, troubles: outages.map { Trouble(part: .provider, seconds: $0) }) { second, _ in
                var home = Home.healthy
                if outages.contains(where: { $0.contains(second) }) { home.provider = .dead }
                return home
            }
        },
        providerOutage("Router ignores pings, provider outage", always: { $0.routerReplies.answers = 0 }),
        providerOutage("Provider edge answers 70%, provider outage", always: { $0.edgeReplies.answers = 0.7 }),
        providerOutage("Provider edge answers 90%, provider outage", always: { $0.edgeReplies.answers = 0.9 }),
        providerOutage("Provider edge answers 40%, provider outage", path: modemPath, answer: .named(["isp"], atLeast: 0.9), always: { $0.edgeReplies.answers = 0.4 }),
        Situation(name: "Provider edge goes quiet for 1 to 6 s at a time, provider outage", path: modemPath, answer: .named(["isp"], atLeast: 0.95)) { random in
            let from = random.between(100...220)
            let end = from + random.between(60...120)
            var quiet: Set<Int> = []
            var next = random.between(5...20)
            while next < end + 90 {
                let length = random.between(1...6)
                quiet.formUnion(next..<(next + length))
                next += length + random.between(8...20)
            }
            let quietSeconds = quiet
            return Plan(length: end + 90, troubles: [Trouble(part: .provider, seconds: from..<end)]) { second, _ in
                var home = Home.healthy
                if (from..<end).contains(second) { home.provider = .dead }
                if quietSeconds.contains(second) { home.edgeReplies.answers = 0 }
                return home
            }
        },
        providerOutage("Provider edge never answers, provider outage", path: modemPath, answer: .named(["undetermined(ispEdgeUnknown)"], atLeast: 0.95), always: { $0.edgeReplies.answers = 0 }),
        providerLoss("Provider loses whole seconds", answer: .named(["isp"], atLeast: 0.7)),
        providerLoss("Provider loses each ping on its own", answer: .named(["isp"], atLeast: 0.8), eachPingAlone: true),
        providerLoss("Provider edge answers 90%, provider loses whole seconds", answer: .named(["isp"], atLeast: 0.8), always: { $0.edgeReplies.answers = 0.9 }),
        providerLoss("Provider edge answers 40%, provider loses whole seconds", answer: .named(["isp"], atLeast: 0.2), always: { $0.edgeReplies.answers = 0.4 }),
        providerLoss("Provider edge never answers, provider loses whole seconds", answer: .named(["undetermined(ispEdgeUnknown)"], atLeast: 0.9), always: { $0.edgeReplies.answers = 0 }),
        providerLoss("Provider loses whole seconds, its edge also slows its replies", answer: .named(["isp"], atLeast: 0.9), edge: { home, random in
            home.edgeReplies.slownessMs = random.between(50...250)
        }),
        providerLoss("Provider loses whole seconds, its edge also drops replies", answer: .named(["undetermined(ispEdgeUnknown)", "isp"], atLeast: 0.9), edge: { home, random in
            home.edgeReplies.answers = random.between(0.6...0.9)
        }),
        steady("Provider congested past its edge", path: modemPath, blame: .provider, answer: .named(["isp"], atLeast: 0.9)) { home, random in
            home.provider.queueMs = random.between(150...350)
            return none
        },
        steady("Provider congested past its edge, the edge also slows its replies", path: modemPath, blame: .provider, answer: .named(["undetermined(ispEdgeUnknown)", "isp"], atLeast: 0.95)) { home, random in
            home.provider.queueMs = random.between(150...350)
            home.edgeReplies.slownessMs = random.between(50...250)
            return none
        },
    ]

    static let nothingWrong: [Situation] = [
        steady("Provider edge slows its replies, the path is fine", path: modemPath, blame: nil, answer: .nothing(atLeast: 0.99)) { home, random in
            home.edgeReplies.slownessMs = random.between(50...300)
            home.edgeReplies.answers = random.between(0.5...1)
            return none
        },
        Situation(name: "Asleep 10 min, Wi-Fi up at wake", answer: .nothing(atLeast: 0.99)) { _ in
            Plan(length: 1200, asleep: 200..<800) { _, _ in .healthy }
        },
        Situation(name: "Asleep 10 min, 2 to 12 s to rejoin", answer: .nothing(atLeast: 0.99)) { random in
            let rejoin = 800 + random.between(2...12)
            return Plan(length: 1000, asleep: 200..<800) { second, _ in
                var home = Home.healthy
                home.joined = !(800..<rejoin).contains(second)
                return home
            }
        },
        Situation(name: "Two-hour call, no loss", answer: .nothing(atLeast: 0.99)) { _ in
            Plan(length: 7200) { _, _ in
                var home = Home.healthy
                home.strayLossOfWholeSeconds = 0
                home.strayLossOfEachPing = 0
                return home
            }
        },
        Situation(name: "Two-hour call, 1 second in 500 loses every ping", answer: .nothing(atLeast: 0.99)) { _ in
            Plan(length: 7200) { _, _ in .healthy }
        },
    ]

    private static func badStart(_ name: String, _ part: Part, path: PathMap = modemPath, answer: Answer, _ spoil: @escaping @Sendable (inout Home) -> Void) -> Situation {
        Situation(name: name, path: path, answer: answer) { random in
            let better = random.between(20...70)
            let from = better + random.between(20...60)
            let end = from + random.between(60...100)
            return Plan(length: end + 80, troubles: [Trouble(part: part, seconds: 0..<better), Trouble(part: .provider, seconds: from..<end)]) { second, _ in
                var home = Home.healthy
                if second < better { spoil(&home) }
                if (from..<end).contains(second) { home.provider = .dead }
                return home
            }
        }
    }

    private static func learnedDuringUpload(_ name: String, part: Part, uploadStops: Bool, path: PathMap = modemPath, answer: Answer, _ spoil: @escaping @Sendable (inout Home) -> Void) -> Situation {
        Situation(name: name, path: path, answer: answer) { random in
            let from = random.between(150...220)
            let end = from + random.between(60...120)
            let queue = random.between(30.0...90.0)
            let stop = uploadStops ? from - random.between(0...40) : end + 90
            return Plan(length: end + 90, troubles: [Trouble(part: .line, seconds: 0..<stop), Trouble(part: part, seconds: from..<end)]) { second, _ in
                var home = Home.healthy
                if second < stop {
                    home.line.queueMs = queue
                    home.line.lossOfEachPing = 0.01
                }
                if (from..<end).contains(second) { spoil(&home) }
                return home
            }
        }
    }

    static let poorBaselines: [Situation] = [
        badStart("Starts in interference, then a provider outage", .wifi, answer: .named(["isp"], atLeast: 0.8)) { $0.air.lossOfWholeSeconds = 0.25; $0.air.queueOfEachPingMs = 80 },
        badStart("Starts with each ping lost on its own on weak Wi-Fi, then a provider outage", .wifi, answer: .named(["isp"], atLeast: 0.75)) { $0.air.lossOfEachPing = 0.2; $0.signal = -82 },
        badStart("Starts with the line losing pings, then a provider outage", .line, answer: .named(["isp"], atLeast: 0.75)) { $0.line.lossOfEachPing = 0.2 },
        badStart("Starts with the line down, then a provider outage", .line, answer: .named(["isp"], atLeast: 0.9)) { $0.line = .dead },
        badStart("Starts with the line full, then a provider outage", .line, answer: .named(["isp"], atLeast: 0.55)) { $0.line.queueMs = 250 },
        badStart("Starts with the provider losing whole seconds, then an outage", .provider, answer: .named(["isp"], atLeast: 0.8)) { $0.provider.lossOfWholeSeconds = 0.25 },
        learnedDuringUpload("Upload from the start, then a provider outage", part: .provider, uploadStops: true, answer: .named(["isp"], atLeast: 0.7)) { $0.provider = .dead },
        learnedDuringUpload("Upload from the start and through a provider outage", part: .provider, uploadStops: false, answer: .named(["isp"], atLeast: 0.65)) { $0.provider = .dead },
        learnedDuringUpload("Upload from the start and while the provider loses whole seconds", part: .provider, uploadStops: false, answer: .named(["isp"], atLeast: 0.55)) { $0.provider.lossOfWholeSeconds = 0.25 },
        learnedDuringUpload("Upload from the start, then the provider is congested", part: .provider, uploadStops: true, answer: .named(["isp"], atLeast: 0.7)) { $0.provider.queueMs = 250 },
        learnedDuringUpload("Upload from the start, then interference", part: .wifi, uploadStops: true, answer: .named(["wifiOrRouter"], atLeast: 0.6)) { $0.air.lossOfWholeSeconds = 0.25; $0.air.queueOfEachPingMs = 100 },
        learnedDuringUpload("Upload from the start, then the line is cut", part: .line, uploadStops: true, answer: .named(["modemOrLine(true)"], atLeast: 0.85)) { $0.line = .dead },
        Situation(name: "Asleep 10 min, provider down at wake", path: modemPath, answer: .named(["isp"], atLeast: 0.95)) { random in
            let rejoin = 800 + random.between(0...8)
            return Plan(length: 1000, troubles: [Trouble(part: .provider, seconds: 800..<900)], asleep: 200..<800) { second, _ in
                var home = Home.healthy
                home.joined = !(800..<rejoin).contains(second)
                if (800..<900).contains(second) { home.provider = .dead }
                return home
            }
        },
    ]

    private static func lastingRise(_ name: String, to added: ClosedRange<Double>, atProvider: Bool, part: Part?, answer: Answer) -> Situation {
        Situation(name: name, path: modemPath, answer: answer) { random in
            let from = random.between(100...400)
            let milliseconds = random.between(added)
            let length = from + 900
            return Plan(length: length, troubles: part.map { [Trouble(part: $0, seconds: from..<length)] } ?? []) { second, _ in
                var home = Home.healthy
                guard second >= from else { return home }
                if atProvider { home.provider.addedMs = milliseconds } else { home.line.addedMs = milliseconds }
                return home
            }
        }
    }

    private static func riseThen(_ name: String, _ part: Part, answer: Answer, _ spoil: @escaping @Sendable (inout Home) -> Void) -> Situation {
        Situation(name: name, path: modemPath, answer: answer) { random in
            let from = random.between(100...300)
            let milliseconds = random.between(20.0...250.0)
            let atProvider = random.happens(0.5)
            let fault = from + random.between(30...700)
            let end = fault + random.between(60...120)
            return Plan(length: end + 90, troubles: [Trouble(part: part, seconds: fault..<end)]) { second, _ in
                var home = Home.healthy
                if second >= from {
                    if atProvider { home.provider.addedMs = milliseconds } else { home.line.addedMs = milliseconds }
                }
                if (fault..<end).contains(second) { spoil(&home) }
                return home
            }
        }
    }

    static let lastingChanges: [Situation] = [
        lastingRise("Delay rises 20 to 75 ms for good, at the provider", to: 20...75, atProvider: true, part: nil, answer: .nothing(atLeast: 0.99)),
        lastingRise("Delay rises 20 to 75 ms for good, on the line", to: 20...75, atProvider: false, part: nil, answer: .nothing(atLeast: 0.99)),
        lastingRise("Delay settles just under the poor limit", to: 230...275, atProvider: true, part: nil, answer: .nothing(atLeast: 0.99)),
        lastingRise("Delay settles just over the poor limit, at the provider", to: 300...360, atProvider: true, part: .provider, answer: .named(["isp"], atLeast: 0.95)),
        lastingRise("Delay settles just over the poor limit, on the line", to: 300...360, atProvider: false, part: .line, answer: .named(["modemOrLine(true)"], atLeast: 0.95)),
        riseThen("Delay rises for good, then a provider outage", .provider, answer: .named(["isp"], atLeast: 0.95)) { $0.provider = .dead },
        riseThen("Delay rises for good, then the line is cut", .line, answer: .named(["modemOrLine(true)"], atLeast: 0.95)) { $0.line = .dead },
        riseThen("Delay rises for good, then the line drops whole seconds", .line, answer: .named(["modemOrLine(true)"], atLeast: 0.7)) { $0.line.lossOfWholeSeconds = 0.25 },
        riseThen("Delay rises for good, then the provider loses whole seconds", .provider, answer: .named(["isp"], atLeast: 0.7)) { $0.provider.lossOfWholeSeconds = 0.25 },
        riseThen("Delay rises for good, then interference", .wifi, answer: .named(["wifi", "wifiOrRouter"], atLeast: 0.9)) { $0.air.lossOfWholeSeconds = 0.25; $0.air.queueOfEachPingMs = 100 },
    ]

    private static func turnedOffDuring(_ name: String, _ part: Part, answer: Answer, _ spoil: @escaping @Sendable (inout Home, Int) -> Void) -> [Situation] {
        [5, 30, 90].map { seconds in
            Situation(name: "\(name), Wi-Fi turned off for \(seconds) s", path: modemPath, answer: answer) { random in
                let from = random.between(100...220)
                let off = from + random.between(3...40)
                let on = off + seconds
                let end = on + random.between(20...60)
                return Plan(length: end + 90, troubles: [Trouble(part: part, seconds: from..<end)]) { second, _ in
                    var home = Home.healthy
                    if (from..<end).contains(second) { spoil(&home, second - from) }
                    home.wifiIsOn = !(off..<on).contains(second)
                    if (on..<(on + 4)).contains(second) { home.joined = false }
                    return home
                }
            }
        }
    }

    static let turnedOff: [Situation] = [
        turnedOffDuring("Provider outage", .provider, answer: .named(["isp"], atLeast: 0.9)) { home, _ in home.provider = .dead },
        turnedOffDuring("Line cut", .line, answer: .named(["modemOrLine(true)"], atLeast: 0.9)) { home, _ in home.line = .dead },
        turnedOffDuring("Modem reboot", .modem, answer: .named(["modemOrLine(false)"], atLeast: 0.9)) { home, _ in home.modem = .dead; home.line = .dead },
        turnedOffDuring("Router reboot", .router, answer: .named(["wifiOrRouter", "router"], atLeast: 0.95)) { home, second in home.router = .dead; home.joined = second < 4 },
        turnedOffDuring("Frozen router", .router, answer: .named(["wifiOrRouter"], atLeast: 0.95)) { home, _ in home.router = .dead },
        turnedOffDuring("Wi-Fi stall", .wifi, answer: .named(["wifiOrRouter"], atLeast: 0.95)) { home, _ in home.air = .dead },
    ].flatMap(\.self) + [
        steady("Wi-Fi turned off while nothing else is wrong", path: modemPath, blame: .wifi, lasting: 5...90, answer: .named(["wifiOrRouter"], atLeast: 0.95)) { home, _ in
            home.wifiIsOn = false
            return none
        },
    ]

    static let networkGone: [Situation] = [
        steady("Router reboot of 40 to 180 s", path: modemPath, blame: .router, lasting: 40...180, answer: .named(["router"], atLeast: 0.9)) { home, random in
            home.router = .dead
            let held = random.between(0...6)
            return { home, second in home.joined = second < held }
        },
        steady("Wi-Fi stalls for 5 to 60 s while joined", path: modemPath, blame: .wifi, lasting: 5...60, answer: .named(["wifiOrRouter"], atLeast: 0.9)) { home, _ in
            home.air = .dead
            return none
        },
        steady("Wi-Fi stalls, then the Mac drops off it and rejoins within 20 s", path: modemPath, blame: .wifi, lasting: 25...35, answer: .named(["wifiOrRouter"], atLeast: 0.95)) { home, random in
            home.air = .dead
            let held = random.between(15...22)
            return { home, second in home.joined = second < held }
        },
        Situation(name: "Provider outage, then someone restarts the router", path: modemPath, answer: .named(["isp"], atLeast: 0.95)) { random in
            let from = random.between(100...220)
            let restart = from + random.between(15...60)
            let end = restart + random.between(100...160)
            return Plan(length: end + 90, troubles: [Trouble(part: .provider, seconds: from..<end)]) { second, _ in
                var home = Home.healthy
                if (from..<end).contains(second) { home.provider = .dead }
                if (restart..<(restart + 70)).contains(second) { home.router = .dead; home.joined = false }
                return home
            }
        },
        Situation(name: "Provider edge never answers, provider outage, then someone restarts the router", path: modemPath, answer: .named(["undetermined(ispEdgeUnknown)"], atLeast: 0.95)) { random in
            let from = random.between(100...220)
            let restart = from + random.between(15...60)
            let end = restart + random.between(100...160)
            return Plan(length: end + 90, troubles: [Trouble(part: .provider, seconds: from..<end)]) { second, _ in
                var home = Home.healthy
                home.edgeReplies.answers = 0
                if (from..<end).contains(second) { home.provider = .dead }
                if (restart..<(restart + 70)).contains(second) { home.router = .dead; home.joined = false }
                return home
            }
        },
    ]

    static let tooLittleToSay: [Situation] = [
        Situation(name: "Provider down for the whole call", path: modemPath, answer: .named(["undetermined(noHealthyBaseline)"], atLeast: 0.95)) { random in
            let length = random.between(60...200)
            return Plan(length: length, troubles: [Trouble(part: .provider, seconds: 0..<length)]) { _, _ in
                var home = Home.healthy
                home.provider = .dead
                return home
            }
        },
        providerOutage("Provider outage for 3 or 4 s", path: modemPath, answer: .named(["undetermined(notEnoughEvidence)"], atLeast: 0.95), lasting: 3...4),
    ]

    static let all = routerFaults + wifiFaults + modemAndLineFaults + providerFaults + nothingWrong + poorBaselines + lastingChanges + turnedOff + networkGone + tooLittleToSay + onHotspots + movingToHotspots + goingHome + pulledCables
}
