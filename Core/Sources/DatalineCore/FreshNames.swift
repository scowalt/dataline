import Foundation

public enum FreshNames {
    public static let wildcardZones = ["dnscheck.scowalt.com", "1-1-1-1.sslip.io", "1-1-1-1.nip.io"]

    public static func make() -> [String] {
        wildcardZones.map { "dl\(UUID().uuidString.lowercased().filter(\.isHexDigit).prefix(16)).\($0)" }
    }
}
