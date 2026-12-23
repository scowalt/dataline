import Foundation

public enum Culprit: Sendable, Equatable, Codable {
    public enum Reason: String, Sendable, Codable {
        case noHealthyBaseline
        case routerNeverAnswered
        case ispEdgeUnknown
        case vpn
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
