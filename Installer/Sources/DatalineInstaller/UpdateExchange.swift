import Foundation

public struct UpdateExchange: Sendable {
    private let installed: URL
    private let candidate: URL

    public init(installed: URL, candidate: URL) {
        self.installed = installed
        self.candidate = candidate
    }

    public func perform(
        validate: (URL, URL) throws -> Void,
        ready: () async -> Bool,
        relaunch: () async throws -> Bool
    ) async throws -> Bool {
        try validate(installed, candidate)
        guard await ready() else { return false }
        try swap()
        do {
            if try await relaunch() { return true }
        } catch {
            try swap()
            throw error
        }
        try swap()
        return false
    }

    private func swap() throws {
        guard renamex_np(candidate.path, installed.path, UInt32(RENAME_SWAP)) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
    }
}
