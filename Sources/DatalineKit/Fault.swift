#if os(macOS) && DEBUG
import DatalineCore
import Foundation

public struct Fault: Sendable {
    private var leg: Leg
    private var seconds: Range<Double>

    public init?(_ text: String) {
        let parts = text.split(separator: "@")
        let bounds = parts.last?.split(separator: "-").compactMap { Double($0) } ?? []
        guard parts.count == 2, let leg = Leg(rawValue: String(parts[0])), bounds.count == 2, bounds[0] < bounds[1] else { return nil }
        self.leg = leg
        seconds = bounds[0]..<bounds[1]
    }

    func apply(to beat: Beat, callStart: Date) -> Beat {
        guard seconds.contains(beat.time.timeIntervalSince(callStart)) else { return beat }
        func silenced(_ reply: Reply, _ other: Leg) -> Reply {
            reaches(other) && reply != .notProbed ? .silent : reply
        }
        var beat = beat
        beat.router = silenced(beat.router, .router)
        beat.homeBox = silenced(beat.homeBox, .homeBox)
        beat.ispEdge = silenced(beat.ispEdge, .ispEdge)
        beat.internet = beat.internet.map { silenced($0, .internet) }
        return beat
    }

    func apply(to trace: Trace, path: PathMap, callStart: Date) -> Trace {
        guard seconds.contains(trace.time.timeIntervalSince(callStart)) else { return trace }
        let firstSilentTTL = switch leg {
        case .router: 1
        case .homeBox: 2
        case .ispEdge: path.ispEdge?.ttl ?? 2
        case .internet: (path.ispEdge?.ttl ?? 1) + 1
        }
        var trace = trace
        trace.hops = trace.hops.map { $0.ttl < firstSilentTTL ? $0 : TraceHop(ttl: $0.ttl, address: nil, milliseconds: nil) }
        return trace
    }

    private func reaches(_ other: Leg) -> Bool {
        Leg.allCases.firstIndex(of: other)! >= Leg.allCases.firstIndex(of: leg)!
    }
}
#endif
