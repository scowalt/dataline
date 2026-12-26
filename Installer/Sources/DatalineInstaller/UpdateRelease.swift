import CryptoKit
import Foundation

public struct UpdateRelease: Sendable {
    public static let feed = URL(string: "https://api.github.com/repos/scowalt/dataline/releases/latest")!
    static let maximumBytes = 32 * 1024 * 1024

    public let version: String
    public let url: URL
    public let size: Int
    private let digest: String

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let state: String
            let size: Int
            let digest: String?
            let browser_download_url: String
        }

        let tag_name: String
        let draft: Bool
        let prerelease: Bool
        let assets: [Asset]
    }

    public init?(metadata: Data, installed: AppVersion) throws {
        let release = try JSONDecoder().decode(Release.self, from: metadata)
        let version = String(release.tag_name.dropFirst())
        guard !release.draft, !release.prerelease, release.tag_name.first == "v",
              Self.stable(version), let offered = AppVersion(version) else { throw Problem.damagedDownload }
        guard offered > installed else { return nil }
        let assets = release.assets.filter { $0.name == "dataline.aar" }
        let path = "https://github.com/scowalt/dataline/releases/download/v\(version)/dataline.aar"
        guard assets.count == 1, let asset = assets.first, asset.state == "uploaded",
              asset.browser_download_url == path, let url = URL(string: path),
              (1...Self.maximumBytes).contains(asset.size),
              let digest = asset.digest, digest.hasPrefix("sha256:"), digest.count == 71,
              digest.dropFirst(7).allSatisfy({ $0.isASCII && $0.isHexDigit }) else { throw Problem.damagedDownload }
        self.version = version
        self.url = url
        size = asset.size
        self.digest = digest
    }

    static func stable(_ version: String) -> Bool {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 3 && parts.allSatisfy { part in
            guard let number = Int(part) else { return false }
            return number >= 0 && String(number) == part
        }
    }

    public func verify(_ archive: Data) throws {
        guard archive.count == size,
              digest == "sha256:" + SHA256.hash(data: archive).map({ String(format: "%02x", $0) }).joined()
        else { throw Problem.damagedDownload }
    }
}
