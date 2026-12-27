import Foundation
#if canImport(Glibc)
import Glibc
private let streamSocket = Int32(SOCK_STREAM.rawValue)
#else
import Darwin
private let streamSocket = SOCK_STREAM
#endif

final class LocalServer: @unchecked Sendable {
    struct Request: Sendable {
        var method: String
        var path: String
        var authorization: String?
        var body: Data
    }

    struct Response: Sendable {
        var status: Int
        var body = ""
        var headers: [String] = []
        var delay: Double = 0
        var waitForDisconnect = false
    }

    let port: UInt16
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var received: [Request] = []
    private var disconnected = false
    private var answers: @Sendable (Request) -> Response = { _ in Response(status: 204) }

    var sawDisconnect: Bool { lock.withLock { disconnected } }
    var url: URL { URL(string: "http://127.0.0.1:\(port)")! }

    var requests: [Request] { lock.withLock { received } }

    init(listening: Bool = true) {
        let probe = Self.bind(port: 0)
        var address = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(probe, $0, &length) }
        }
        port = UInt16(bigEndian: address.sin_port)
        close(probe)
        if listening { start() }
    }

    func answer(_ answers: @escaping @Sendable (Request) -> Response) {
        lock.withLock { self.answers = answers }
    }

    func start() {
        let descriptor = Self.bind(port: port)
        precondition(listen(descriptor, 16) == 0, "can't listen")
        lock.withLock { listener = descriptor }
        Thread.detachNewThread { [weak self] in
            while true {
                let client = accept(descriptor, nil, nil)
                guard client >= 0, let self else { return }
                Thread.detachNewThread { self.serve(client) }
            }
        }
    }

    func stop() {
        let descriptor = lock.withLock {
            defer { listener = -1 }
            return listener
        }
        guard descriptor >= 0 else { return }
        shutdown(descriptor, Int32(SHUT_RDWR))
        close(descriptor)
    }

    private static func bind(port: UInt16) -> Int32 {
        let descriptor = socket(AF_INET, streamSocket, 0)
        var reuse: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #if canImport(Glibc)
                Glibc.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                #else
                Darwin.bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                #endif
            }
        }
        precondition(bound == 0, "can't bind")
        return descriptor
    }

    private func serve(_ client: Int32) {
        defer { close(client) }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 65536)
        while true {
            let count = recv(client, &buffer, buffer.count, 0)
            guard count > 0 else { return }
            data.append(contentsOf: buffer[0..<count])
            guard let request = Self.parse(data) else { continue }
            let answer = lock.withLock {
                received.append(request)
                return answers
            }
            let response = answer(request)
            if response.waitForDisconnect {
                if recv(client, &buffer, 1, 0) <= 0 { lock.withLock { disconnected = true } }
                return
            }
            if response.delay > 0 { Thread.sleep(forTimeInterval: response.delay) }
            let headers = (["Content-Length: \(response.body.utf8.count)", "Connection: close"] + response.headers).joined(separator: "\r\n")
            let text = "HTTP/1.1 \(response.status) Status\r\n\(headers)\r\n\r\n\(response.body)"
            _ = text.withCString { send(client, $0, strlen($0), Int32(MSG_NOSIGNAL)) }
            return
        }
    }

    private static func parse(_ data: Data) -> Request? {
        guard let split = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<split.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        func header(_ name: String) -> String? {
            lines.first { $0.lowercased().hasPrefix("\(name):") }.map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
        }
        let body = data[split.upperBound...]
        guard body.count >= header("content-length").flatMap(Int.init) ?? 0 else { return nil }
        let parts = lines[0].split(separator: " ")
        return Request(method: String(parts[0]), path: String(parts[1]), authorization: header("authorization"), body: Data(body))
    }
}
