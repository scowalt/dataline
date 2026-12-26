import Foundation
import Security

public struct AppOnDisk: Sendable {
    public static let fileName = "dataline.app"
    public static let bundleID = "com.scowalt.dataline"

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public func carried(signedBy team: String?) -> CarriedApp {
        guard let team, isDownload(signedBy: team), let version else { return .damaged }
        return .intact(version)
    }

    public func found(signedBy team: String?) -> FoundApp {
        if isMissing { return .nothing }
        guard isDataline else { return .unrelated }
        if let team, isDownload(signedBy: team), let version { return .download(version) }
        return isSigned(meeting: nil) ? .signedByAnotherStore : .broken
    }

    var isMissing: Bool {
        var status = stat()
        return lstat(url.path, &status) != 0 && errno == ENOENT
    }

    var isDataline: Bool {
        info?["CFBundleIdentifier"] as? String == Self.bundleID
    }

    public func isDownload(signedBy team: String) -> Bool {
        isSigned(meeting: """
            identifier "\(Self.bundleID)" and anchor apple generic \
            and certificate 1[field.1.2.840.113635.100.6.2.6] exists \
            and certificate leaf[field.1.2.840.113635.100.6.1.13] exists \
            and certificate leaf[subject.OU] = "\(team)"
            """)
    }

    private var info: NSDictionary? {
        NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
    }

    private var version: AppVersion? {
        (info?["CFBundleShortVersionString"] as? String).flatMap(AppVersion.init)
    }

    private func isSigned(meeting rule: String?) -> Bool {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        if let rule, SecRequirementCreateWithString(rule as CFString, [], &requirement) != errSecSuccess { return false }
        let everything = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, everything.union(.noNetworkAccess), requirement) == errSecSuccess
    }

    public static func teamOfThisProcess() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var details: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &details) == errSecSuccess else { return nil }
        return (details as NSDictionary?)?[kSecCodeInfoTeamIdentifier] as? String
    }
}
