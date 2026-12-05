import Foundation

public struct Provider: Sendable, Equatable {
    public var name: String
    public var asn: Int?

    public init(name: String, asn: Int?) {
        self.name = name
        self.asn = asn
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
}
