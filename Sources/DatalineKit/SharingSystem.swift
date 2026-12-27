#if os(macOS)
import CryptoKit
import DatalineSharing
import Foundation
import Security
import ServiceManagement

public struct KeychainTokens: TokenStore {
    public struct Failure: Error {
        public var status: OSStatus
    }

    private let service: String

    public init(service: String) {
        self.service = service
    }

    private var item: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "sharing-token"]
    }

    public func read() -> TokenReading {
        var query = item
        query[kSecReturnData] = true
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            guard let data = result as? Data, let token = String(data: data, encoding: .utf8), !token.isEmpty else { return .missing }
            return .token(token)
        case errSecItemNotFound:
            return .missing
        default:
            return .unreadable
        }
    }

    public func fingerprint(for token: String) -> Data {
        Data(SHA256.hash(data: Data(token.utf8)))
    }

    public func write(_ token: String) throws {
        delete()
        var query = item
        query[kSecValueData] = Data(token.utf8)
        query[kSecAttrLabel] = "dataline call sharing"
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    public func delete() {
        SecItemDelete(item as CFDictionary)
    }
}

public struct OpenAtLogin: LoginItem {
    public init() {}

    public var isOn: Bool { SMAppService.mainApp.status == .enabled }

    public func turnOn() throws { try SMAppService.mainApp.register() }

    public func turnOff() throws { try SMAppService.mainApp.unregister() }
}
#endif
