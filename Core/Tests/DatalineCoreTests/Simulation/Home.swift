import DatalineCore
import Foundation

struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(_ name: String, run: Int) {
        state = name.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        state = next() ^ (UInt64(run) &* 0xd134_2543_de82_ef95)
        state = next()
    }

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }

    mutating func unit() -> Double { Double(next() >> 11) / 9_007_199_254_740_992 }

    mutating func happens(_ chance: Double) -> Bool { chance > 0 && unit() < chance }

    mutating func between(_ range: ClosedRange<Double>) -> Double {
        range.lowerBound + (range.upperBound - range.lowerBound) * unit()
    }

    mutating func between(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }
}

struct Segment {
    var lossOfWholeSeconds = 0.0
    var lossOfEachPing = 0.0
    var addedMs = 0.0
    var queueMs = 0.0
    var queueOfEachPingMs = 0.0

    static let dead = Segment(lossOfWholeSeconds: 1)
}

struct Responder {
    var answers = 1.0
    var slownessMs = 0.0
}

struct Home {
    var air = Segment()
    var router = Segment()
    var modem = Segment()
    var line = Segment()
    var edge = Segment()
    var provider = Segment()

    var routerReplies = Responder()
    var modemReplies = Responder()
    var edgeReplies = Responder()

    var joined = true
    var wifiIsOn = true
    var wired = false
    var signal = -50.0
    var noise = -92.0
    var linkRate = 866.0

    var strayLossOfWholeSeconds = 0.002
    var strayLossOfEachPing = 0.001

    static let healthy = Home()

    private static let timeoutMs = 900.0

    func beat(at time: Date, path: PathMap, using random: inout SeededGenerator) -> Beat {
        let wholeSecondLost = random.happens(strayLossOfWholeSeconds)
        let hops = [air, router, modem, line, edge, provider]
        let reachable = hops.map { !random.happens($0.lossOfWholeSeconds) }
        let queues = hops.map { $0.queueMs > 0 ? random.between(0...(2 * $0.queueMs)) : 0 }

        func ping(through count: Int, usualMs: Double, jitterMs: Double, responder: Responder = Responder()) -> Reply {
            guard joined, wifiIsOn, !wholeSecondLost, reachable.prefix(count).allSatisfy(\.self) else { return .silent }
            var delay = usualMs + random.between(0...(2 * jitterMs)) + queues.prefix(count).reduce(0, +) + hops.prefix(count).reduce(0) { $0 + $1.addedMs }
            var lost = random.happens(strayLossOfEachPing) || (responder.answers < 1 && !random.happens(responder.answers))
            for hop in hops.prefix(count) {
                lost = lost || random.happens(hop.lossOfEachPing)
                if hop.queueOfEachPingMs > 0 { delay += random.between(0...(2 * hop.queueOfEachPingMs)) }
            }
            if responder.slownessMs > 0 { delay += random.between(0...(2 * responder.slownessMs)) }
            return lost || delay > Self.timeoutMs ? .silent : .answered(milliseconds: delay)
        }

        let link: LinkReading = !wifiIsOn && !wired ? .off : !joined ? .disconnected : wired ? .wired : .wifi(WiFiReading(
            signalDBm: Int(signal + random.between(-3.0...3.0)),
            noiseDBm: Int(noise + random.between(-2.0...2.0)),
            linkRateMbps: linkRate * random.between(0.6...1.0),
            channel: 44
        ))
        return Beat(
            time: time,
            link: link,
            route: .direct,
            router: path.router == nil ? .notProbed : ping(through: 2, usualMs: 3, jitterMs: 1.5, responder: routerReplies),
            homeBox: path.homeBox == nil ? .notProbed : ping(through: 3, usualMs: 4, jitterMs: 1.5, responder: modemReplies),
            ispEdge: path.ispEdge == nil ? .notProbed : ping(through: 5, usualMs: 11, jitterMs: 3, responder: edgeReplies),
            internet: path.internet.map { _ in ping(through: 6, usualMs: 16, jitterMs: 4) }
        )
    }
}

enum Part: Hashable {
    case wifi
    case router
    case modem
    case line
    case providerFirstMachine
    case provider
    case phone
}

extension Culprit {
    var parts: Set<Part> {
        switch self {
        case .wifi: [.wifi]
        case .router: [.router]
        case .wifiOrRouter: [.wifi, .router]
        case .modemOrLine(homeBoxAnswered: true): [.line, .providerFirstMachine]
        case .modemOrLine: [.modem, .line, .providerFirstMachine]
        case .isp: [.provider, .providerFirstMachine]
        case .undetermined: []
        }
    }

    var label: String {
        switch self {
        case .wifi: "wifi"
        case .router: "router"
        case .wifiOrRouter: "wifiOrRouter"
        case .modemOrLine(let answered): "modemOrLine(\(answered.map { "\($0)" } ?? "nil"))"
        case .isp: "isp"
        case .undetermined(let reason): "undetermined(\(reason.rawValue))"
        }
    }
}

struct Trouble {
    var part: Part
    var seconds: Range<Int>
}
