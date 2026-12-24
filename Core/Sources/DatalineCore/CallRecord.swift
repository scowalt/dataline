import Foundation

public enum Culprit: Sendable, Equatable, Codable {
    public enum Reason: String, Sendable, Codable {
        case noHealthyBaseline
        case notEnoughEvidence
        case routerNeverAnswered
        case ispEdgeUnknown
        case vpn
        case phoneHotspot
    }

    case wifi
    case wifiOrRouter
    case router
    case modemOrLine(homeBoxAnswered: Bool?)
    case isp
    case undetermined(Reason)
}

public struct Incident: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Codable {
        case outage
        case degraded
    }

    public var kind: Kind
    public var start: Date
    public var end: Date?
    public var culprit: Culprit
    public var path: PathMap
    public var beats: [Beat]
    public var traces: [Trace]
}

public struct LegStats: Sendable, Equatable, Codable {
    public var leg: Leg
    public var address: String?
    public var probed: Int
    public var answered: Int
    public var latency: LatencyStats?
}

public enum Medium: String, Sendable, Codable {
    case wifi
    case wired
}

public struct CallNotes: Sendable {
    public var timeZone: String
    public var publicAddress: String?
    private var lastBeat: Date?
    private var medium: Medium?
    private var usedVPN = false
    private var changedNetwork = false

    public init(timeZone: String) {
        self.timeZone = timeZone
    }

    public mutating func add(_ beat: Beat) {
        lastBeat = beat.time
        if beat.route == .vpn { usedVPN = true }
        guard medium == nil else { return }
        switch beat.link {
        case .wifi: medium = .wifi
        case .wired: medium = .wired
        case .disconnected, .off: break
        }
    }

    public mutating func changeNetwork() {
        changedNetwork = true
    }

    public func annotate(_ record: CallRecord) -> CallRecord {
        var record = record
        record.lastBeat = lastBeat
        record.medium = medium
        record.usedVPN = usedVPN
        record.timeZone = timeZone
        record.publicAddress = changedNetwork ? nil : publicAddress
        record.provider?.city = nil
        return record
    }
}

public struct CallRecord: Sendable, Equatable, Codable {
    public static let currentSchemaVersion = 1

    public var schemaVersion = Self.currentSchemaVersion
    public var app: String
    public var start: Date
    public var end: Date?
    public var path: PathMap
    public var provider: Provider?
    public var incidents: [Incident]
    public var stats: [LegStats]
    public var lastBeat: Date?
    public var medium: Medium?
    public var usedVPN: Bool?
    public var timeZone: String?
    public var publicAddress: String?

    public mutating func closeAtLastBeat() {
        guard end == nil else { return }
        let time = lastBeat ?? start
        for index in incidents.indices where incidents[index].end == nil {
            incidents[index].end = max(time, incidents[index].start)
        }
        end = time
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
