import DatalineCore
import Foundation
import Network

#if os(macOS)
import CoreWLAN
#else
import NetworkExtension
#endif

enum Probes {
    static let probeTimeout: TimeInterval = 5

    static func makeSession(bypassingProxy: Bool) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = probeTimeout
        configuration.timeoutIntervalForResource = probeTimeout
        if bypassingProxy { configuration.connectionProxyDictionary = [:] }
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }

    static func currentPath() async -> NWPath {
        await withCheckedContinuation { continuation in
            let monitor = NWPathMonitor()
            let once = Once()
            monitor.pathUpdateHandler = { path in
                if once.claim() {
                    monitor.cancel()
                    continuation.resume(returning: path)
                }
            }
            monitor.start(queue: DispatchQueue(label: "dataline.path"))
        }
    }

    static func link(of path: NWPath) async -> Link {
        let physical = path.availableInterfaces.first { [.wifi, .wiredEthernet, .cellular].contains($0.type) }
        return switch physical?.type {
        case .wifi: .wifi(name: await wifiName(), signalDBm: wifiSignal())
        case .wiredEthernet: .wired
        case .cellular: .cellular
        default: path.status == .satisfied ? .other : .none
        }
    }

    static func wifiName() async -> String? {
        #if os(macOS)
        CWWiFiClient.shared().interface()?.ssid()
        #else
        await NEHotspotNetwork.fetchCurrent()?.ssid
        #endif
    }

    static func wifiSignal() -> Int? {
        #if os(macOS)
        guard let rssi = CWWiFiClient.shared().interface()?.rssiValue(), rssi != 0 else { return nil }
        return rssi
        #else
        nil
        #endif
    }

    static func captive(_ endpoint: CaptiveEndpoint) async -> CaptiveCheck {
        var request = URLRequest(url: endpoint.url)
        request.setValue("close", forHTTPHeaderField: "Connection")
        let session = makeSession(bypassingProxy: true)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (body, response) = try await session.data(for: request, delegate: NoRedirects())
            guard let http = response as? HTTPURLResponse else {
                return CaptiveCheck(endpoint: endpoint, result: .unreachable)
            }
            let result = endpoint.classify(status: http.statusCode, location: http.value(forHTTPHeaderField: "Location"), body: body)
            return CaptiveCheck(endpoint: endpoint, result: result)
        } catch {
            return CaptiveCheck(endpoint: endpoint, result: .unreachable)
        }
    }

    static func resolves(_ name: String) async -> Bool {
        await withCheckedContinuation { continuation in
            let once = Once()
            DispatchQueue.global(qos: .userInitiated).async {
                var hints = addrinfo()
                hints.ai_socktype = SOCK_STREAM
                var result: UnsafeMutablePointer<addrinfo>?
                let status = getaddrinfo(name, "443", &hints, &result)
                if let result { freeaddrinfo(result) }
                if once.claim() { continuation.resume(returning: status == 0) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + probeTimeout) {
                if once.claim() { continuation.resume(returning: false) }
            }
        }
    }

    static let internetAddresses = ["1.1.1.1", "8.8.8.8"]

    static func connects(to address: String) async -> Bool {
        let connection = NWConnection(host: NWEndpoint.Host(address), port: 443, using: .tcp)
        let queue = DispatchQueue(label: "dataline.tcp.\(address)")
        let outcome: Bool = await withCheckedContinuation { continuation in
            let once = Once()
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.claim() { continuation.resume(returning: true) }
                case .failed, .cancelled, .waiting:
                    if once.claim() { continuation.resume(returning: false) }
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + probeTimeout) {
                if once.claim() { continuation.resume(returning: false) }
            }
        }
        connection.cancel()
        return outcome
    }

    static func provider() async -> Provider? {
        await lookUpProvider()?.provider
    }

    static func lookUpProvider() async -> (provider: Provider, publicAddress: String?)? {
        let session = makeSession(bypassingProxy: false)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: Provider.lookupURL)
        request.setValue("https://speed.cloudflare.com/", forHTTPHeaderField: "Referer")
        guard let (body, _) = try? await session.data(for: request), var provider = Provider(cloudflareMeta: body) else { return nil }
        if let url = provider.peeringDBURL, let (network, _) = try? await session.data(from: url) {
            provider.addPeeringDB(network)
        }
        if let url = provider.logoURL, let (logo, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200 {
            provider.logo = logo
        }
        return (provider, Provider.clientAddress(cloudflareMeta: body))
    }

    static func loads(_ url: URL) async -> Bool {
        let session = makeSession(bypassingProxy: false)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (_, response) = try await session.data(for: URLRequest(url: url), delegate: NoRedirects())
            guard let http = response as? HTTPURLResponse else { return false }
            return (200...299).contains(http.statusCode)
        } catch {
            return false
        }
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            defer { claimed = true }
            return !claimed
        }
    }
}
