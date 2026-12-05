import Foundation

public struct Provider: Sendable, Equatable {
    public var name: String
    public var asn: Int?
    public var shortName: String?
    public var website: URL?
    public var logo: Data?

    public init(name: String, asn: Int?, shortName: String? = nil, website: URL? = nil, logo: Data? = nil) {
        self.name = name
        self.asn = asn
        self.shortName = shortName
        self.website = website
        self.logo = logo
    }

    public static let lookupURL = URL(string: "https://speed.cloudflare.com/meta")!

    public init?(cloudflareMeta data: Data) {
        struct Meta: Decodable {
            var asn: Int?
            var asOrganization: String?
        }
        guard let meta = try? JSONDecoder().decode(Meta.self, from: data),
              let name = meta.asOrganization?.trimmingCharacters(in: .whitespaces), !name.isEmpty
        else { return nil }
        self.init(name: name, asn: meta.asn)
    }

    public var peeringDBURL: URL? {
        asn.flatMap { URL(string: "https://www.peeringdb.com/api/net?asn=\($0)&fields=name,website") }
    }

    public mutating func addPeeringDB(_ data: Data) {
        struct Response: Decodable {
            struct Network: Decodable {
                var name: String?
                var website: String?
            }
            var data: [Network]
        }
        guard let network = (try? JSONDecoder().decode(Response.self, from: data))?.data.first else { return }
        if let name = network.name?.trimmingCharacters(in: .whitespaces), !name.isEmpty { shortName = name }
        website = network.website.flatMap(URL.init(string:)).flatMap { $0.host() == nil ? nil : $0 }
    }

    public var logoURL: URL? {
        guard let host = website?.host() else { return nil }
        return URL(string: "https://www.google.com/s2/favicons?domain=\(host)&sz=128")
    }

    public var label: String {
        if let shortName { return shortName }
        let suffixes = [", LLC", " LLC", ", Inc.", ", Inc", " Inc.", " Inc", ", L.P.", " Ltd.", " Ltd", " Corporation", " Corp."]
        let trimmed = suffixes.first { name.hasSuffix($0) }.map { String(name.dropLast($0.count)) }
        return trimmed ?? name
    }
}
