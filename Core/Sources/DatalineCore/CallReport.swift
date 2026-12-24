import Foundation

public struct CallReport: Encodable, Sendable, Equatable {
    public static let maximumBytes = 250_000

    struct Limits: Sendable {
        var seriesRows: Int
        var traces: Int
    }

    static let limits = [
        Limits(seriesRows: 180, traces: 4),
        Limits(seriesRows: 90, traces: 2),
        Limits(seriesRows: 30, traces: 1),
        Limits(seriesRows: 8, traces: 1),
        Limits(seriesRows: 0, traces: 0),
    ]

    struct ProviderName: Encodable, Sendable, Equatable {
        var name: String
        var asn: Int?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(name, forKey: .name)
            try container.encode(asn, forKey: .asn)
        }

        enum CodingKeys: CodingKey { case name, asn }
    }

    struct LegSetup: Encodable, Sendable, Equatable {
        var leg: Leg
        var address: String?
        var answeredWhenHealthy: Bool

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(leg, forKey: .leg)
            try container.encode(address, forKey: .address)
            try container.encode(answeredWhenHealthy, forKey: .answeredWhenHealthy)
        }

        enum CodingKeys: CodingKey { case leg, address, answeredWhenHealthy }
    }

    struct Cause: Encodable, Sendable, Equatable {
        var kind: String
        var homeBoxAnswered: Bool?
        var reason: String?

        init(_ culprit: Culprit) {
            switch culprit {
            case .wifi: kind = "wifi"
            case .wifiOrRouter: kind = "wifiOrRouter"
            case .router: kind = "router"
            case .modemOrLine(let answered):
                kind = "modemOrLine"
                homeBoxAnswered = answered
            case .isp: kind = "isp"
            case .undetermined(let why):
                kind = "undetermined"
                reason = why.rawValue
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(kind, forKey: .kind)
            try container.encode(homeBoxAnswered, forKey: .homeBoxAnswered)
            try container.encode(reason, forKey: .reason)
        }

        enum CodingKeys: CodingKey { case kind, homeBoxAnswered, reason }
    }

    struct LegReading: Encodable, Sendable, Equatable {
        var leg: Leg
        var medianMs: Int?
        var lossPercent: Int

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(leg, forKey: .leg)
            try container.encode(medianMs, forKey: .medianMs)
            try container.encode(lossPercent, forKey: .lossPercent)
        }

        enum CodingKeys: CodingKey { case leg, medianMs, lossPercent }
    }

    struct Measure: Encodable, Sendable, Equatable {
        var wifiSignalDBm: Int?
        var legs: [LegReading]

        init?(_ beats: [Beat]) {
            guard !beats.isEmpty else { return nil }
            let signals = beats.compactMap(\.link.signalDBm).sorted()
            wifiSignalDBm = signals.isEmpty ? nil : signals[signals.count / 2]
            legs = Leg.allCases.compactMap { leg in
                let samples: [Double?] = beats.flatMap { beat in
                    beat.replies(of: leg).filter { $0 != .notProbed }.map(\.milliseconds)
                }
                guard !samples.isEmpty else { return nil }
                let lost = samples.count - samples.compactMap(\.self).count
                return LegReading(
                    leg: leg,
                    medianMs: LatencyStats(samples: samples).map { Int($0.medianMs.rounded()) },
                    lossPercent: Int((Double(lost) / Double(samples.count) * 100).rounded())
                )
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(wifiSignalDBm, forKey: .wifiSignalDBm)
            try container.encode(legs, forKey: .legs)
        }

        enum CodingKeys: CodingKey { case wifiSignalDBm, legs }
    }

    struct Hop: Encodable, Sendable, Equatable {
        var ttl: Int
        var address: String?
        var ms: Int?

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(ttl, forKey: .ttl)
            try container.encode(address, forKey: .address)
            try container.encode(ms, forKey: .ms)
        }

        enum CodingKeys: CodingKey { case ttl, address, ms }
    }

    struct PathTrace: Encodable, Sendable, Equatable {
        var at: Date
        var hops: [Hop]
    }

    struct Drop: Encodable, Sendable, Equatable {
        var startedAt: Date
        var endedAt: Date?
        var kind: Incident.Kind
        var culprit: Cause
        var link: Medium?
        var linkLost: Bool?
        var during: Measure?
        var after: Measure?
        var series: [[Int?]]
        var traces: [PathTrace]

        init(_ incident: Incident, limits: Limits, addresses: SentAddresses) {
            startedAt = incident.start
            endedAt = incident.end
            kind = incident.kind
            culprit = Cause(incident.culprit)
            link = incident.medium
            linkLost = incident.linkLost
            let end = incident.end
            during = Measure(incident.beats.filter { beat in beat.time >= incident.start && end.map { beat.time < $0 } ?? true })
            after = end.flatMap { end in Measure(incident.beats.filter { $0.time >= end }) }
            series = CallReport.thinned(incident.beats, to: limits.seriesRows, start: incident.start, end: end).map { beat in
                [
                    Int(beat.time.timeIntervalSince(incident.start).rounded()),
                    beat.link.signalDBm,
                    CallReport.fastest(beat, .router),
                    CallReport.fastest(beat, .homeBox),
                    CallReport.fastest(beat, .ispEdge),
                    CallReport.fastest(beat, .internet),
                ]
            }
            traces = CallReport.spread(incident.traces, to: limits.traces).map { trace in
                PathTrace(at: trace.time, hops: trace.hops.map { hop in
                    Hop(ttl: hop.ttl, address: addresses.sent(hop.address), ms: hop.milliseconds.map { Int($0.rounded()) })
                })
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(startedAt, forKey: .startedAt)
            try container.encode(endedAt, forKey: .endedAt)
            try container.encode(kind, forKey: .kind)
            try container.encode(culprit, forKey: .culprit)
            try container.encode(link, forKey: .link)
            try container.encode(linkLost, forKey: .linkLost)
            try container.encode(during, forKey: .during)
            try container.encode(after, forKey: .after)
            try container.encode(series, forKey: .series)
            try container.encode(traces, forKey: .traces)
        }

        enum CodingKeys: CodingKey { case startedAt, endedAt, kind, culprit, link, linkLost, during, after, series, traces }
    }

    var schemaVersion = 1
    var app = "zoom"
    var appVersion: String
    var startedAt: Date
    var endedAt: Date?
    var timeZone: String
    var link: String
    var vpn: Bool
    var provider: ProviderName?
    var legs: [LegSetup]
    var incidents: [Drop]

    init(record: CallRecord, appVersion: String, limits: Limits, incidents: [Incident]) {
        let addresses = SentAddresses(publicAddress: record.publicAddress)
        let path = (record.incidents.first { !$0.path.isPhoneHotspot } ?? record.incidents.first)?.path ?? record.path
        self.appVersion = String(appVersion.prefix(64))
        startedAt = record.start
        endedAt = record.end
        timeZone = record.timeZone ?? "UTC"
        link = record.medium?.rawValue ?? "other"
        vpn = record.usedVPN ?? false
        provider = record.provider.map { ProviderName(name: String($0.label.prefix(200)), asn: $0.asn) }
        legs = Leg.allCases.map { leg in
            let address = leg == .internet ? nil : path.address(of: leg, target: 0)
            return LegSetup(leg: leg, address: addresses.sent(address), answeredWhenHealthy: path.answeredWhileHealthy.contains(leg))
        }
        self.incidents = incidents.map { Drop($0, limits: limits, addresses: addresses) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(app, forKey: .app)
        try container.encode(appVersion, forKey: .appVersion)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(endedAt, forKey: .endedAt)
        try container.encode(timeZone, forKey: .timeZone)
        try container.encode(link, forKey: .link)
        try container.encode(vpn, forKey: .vpn)
        try container.encode(provider, forKey: .provider)
        try container.encode(legs, forKey: .legs)
        try container.encode(incidents, forKey: .incidents)
    }

    enum CodingKeys: CodingKey {
        case schemaVersion, app, appVersion, startedAt, endedAt, timeZone, link, vpn, provider, legs, incidents
    }

    public static func body(for record: CallRecord, appVersion: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        func encoded(_ limits: Limits, _ incidents: [Incident]) throws -> Data {
            try encoder.encode(CallReport(record: record, appVersion: appVersion, limits: limits, incidents: incidents))
        }
        for limit in limits {
            let data = try encoded(limit, record.incidents)
            if data.count < maximumBytes { return data }
        }
        var kept = record.incidents.count
        while true {
            kept = kept * 3 / 4
            let longest = record.incidents.sorted { duration($0, in: record) > duration($1, in: record) }.prefix(kept)
            let data = try encoded(limits[limits.count - 1], longest.sorted { $0.start < $1.start })
            if data.count < maximumBytes || kept == 0 { return data }
        }
    }

    private static func duration(_ incident: Incident, in record: CallRecord) -> Double {
        (incident.end ?? record.lastBeat ?? incident.start).timeIntervalSince(incident.start)
    }

    static func fastest(_ beat: Beat, _ leg: Leg) -> Int? {
        beat.replies(of: leg).compactMap(\.milliseconds).min().map { Int($0.rounded()) }
    }

    static func thinned(_ beats: [Beat], to limit: Int, start: Date, end: Date?) -> [Beat] {
        guard beats.count > limit else { return beats }
        let last = beats.count - 1
        var kept = Set([
            0,
            last,
            beats.firstIndex { $0.time >= start } ?? 0,
            end.flatMap { end in beats.lastIndex { $0.time < end } } ?? last,
        ].prefix(limit))
        kept.formUnion(spread(Array(0...last), to: limit - kept.count))
        return kept.sorted().map { beats[$0] }
    }

    static func spread<Element>(_ items: [Element], to limit: Int) -> [Element] {
        guard items.count > limit else { return items }
        guard limit > 1 else { return Array(items.prefix(max(limit, 0))) }
        return (0..<limit).map { items[$0 * (items.count - 1) / (limit - 1)] }
    }
}

struct SentAddresses: Sendable {
    private let publicAddress: String?

    init(publicAddress: String?) {
        self.publicAddress = publicAddress.flatMap { Self.octets($0) == nil ? nil : $0 }
    }

    func sent(_ address: String?) -> String? {
        guard let address else { return nil }
        if let publicAddress { return address == publicAddress ? nil : address }
        return Self.isLocal(address) ? address : nil
    }

    private static func octets(_ address: String) -> [UInt8]? {
        let parts = address.split(separator: ".", omittingEmptySubsequences: false)
        let octets = parts.compactMap { UInt8($0) }
        return parts.count == 4 && octets.count == 4 ? octets : nil
    }

    private static func isLocal(_ address: String) -> Bool {
        guard let octets = octets(address) else { return false }
        return switch (octets[0], octets[1]) {
        case (10, _), (127, _), (169, 254), (192, 168): true
        case (172, 16...31), (100, 64...127): true
        default: false
        }
    }
}

extension LinkReading {
    var signalDBm: Int? {
        if case .wifi(let reading) = self { reading.signalDBm } else { nil }
    }
}
