import Foundation
import Synchronization

@MainActor
final class NativeErrors {
    private struct Link {
        let fingerprint: Data
        var reports: [ReportOutbox.Failure: Task<Void, Never>] = [:]
    }

    private static let consentKey = "sharing.outboxErrors.v1"
    private nonisolated let active = Mutex<Link?>(nil)
    private nonisolated let tokens: any TokenStore
    private let defaults: any SharingDefaults
    private let client: SharingClient
    private let build: String?

    init(server: URL, build: String?, defaults: any SharingDefaults, tokens: any TokenStore) {
        self.tokens = tokens
        self.defaults = defaults
        self.client = SharingClient(server: server, timeout: 3)
        self.build = build.flatMap {
            $0.utf8.count <= 32 && $0.wholeMatch(of: /[0-9]+(?:\.[0-9]+){0,2}/) != nil ? $0 : nil
        }
    }

    func consent(to token: String) {
        guard build != nil else { return }
        defaults.set(tokens.fingerprint(for: token), forKey: Self.consentKey)
        resume()
    }

    func resume() {
        guard build != nil, let fingerprint = defaults.data(forKey: Self.consentKey) else { return }
        active.withLock { link in
            if link == nil { link = Link(fingerprint: fingerprint) }
        }
    }

    func pause() {
        active.withLock { link in
            link?.reports.values.forEach { $0.cancel() }
            link = nil
        }
    }

    func revoke() {
        pause()
        defaults.removeObject(forKey: Self.consentKey)
    }

    private nonisolated func readableToken(for fingerprint: Data) -> String? {
        guard case .token(let token) = tokens.read(), !token.isEmpty, tokens.fingerprint(for: token) == fingerprint else { return nil }
        return token
    }

    nonisolated func record(_ failure: ReportOutbox.Failure) {
        active.withLock { link in
            guard let fingerprint = link?.fingerprint, link?.reports[failure] == nil,
                  readableToken(for: fingerprint) != nil else { return }
            link?.reports[failure] = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, let build, let token = readableToken(for: fingerprint) else { return }
                do {
                    try await client.report(failure, build: build, token: token)
                } catch SharingClient.Failure.unauthorized {
                    if !Task.isCancelled { revoke() }
                } catch {}
            }
        }
    }
}
