import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SharingClient: Sendable {
    public enum Failure: Error, Equatable {
        case unauthorized
        case notFound
        case rejected(status: Int)
        case unreachable
    }

    public struct Linked: Sendable, Decodable {
        public var token: String
        public var sharingWith: String
    }

    public var server: URL
    private let session: URLSession

    public init(server: URL, timeout: TimeInterval = 30) {
        self.server = server
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.urlCache = nil
        session = URLSession(configuration: configuration, delegate: RefuseRedirects(), delegateQueue: nil)
    }

    public func link(code: String) async throws -> Linked {
        let data = try await send("POST", "v1/link", body: JSONEncoder().encode(["code": code]))
        guard let linked = try? JSONDecoder().decode(Linked.self, from: data), !linked.token.isEmpty else { throw Failure.unreachable }
        return linked
    }

    public func put(_ report: Data, id: UUID, token: String) async throws {
        _ = try await send("PUT", "v1/calls/\(id.uuidString.lowercased())", token: token, body: report)
    }

    public func checkIn(appVersion: String, token: String) async throws {
        _ = try await send("POST", "v1/checkin", token: token, body: JSONEncoder().encode(["appVersion": appVersion]))
    }

    func report(_ failure: ReportOutbox.Failure, build: String, token: String) async throws {
        let body = try JSONEncoder().encode(["code": failure.rawValue, "platform": "macos", "build": build])
        _ = try await send("POST", "v1/native-errors", token: token, body: body, diagnostic: true)
    }

    public func deleteDevice(token: String) async throws {
        _ = try await send("DELETE", "v1/device", token: token)
    }

    private func send(_ method: String, _ path: String, token: String? = nil, body: Data? = nil, diagnostic: Bool = false) async throws -> Data {
        var request = URLRequest(url: server.appending(path: path))
        request.httpMethod = method
        request.httpBody = body
        if diagnostic {
            request.httpShouldHandleCookies = false
            request.setValue("dataline", forHTTPHeaderField: "User-Agent")
            request.setValue("*", forHTTPHeaderField: "Accept-Language")
        }
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else {
            throw Failure.unreachable
        }
        switch http.statusCode {
        case 200...299: return data
        case 401: throw Failure.unauthorized
        case 404: throw Failure.notFound
        case 408, 429: throw Failure.unreachable
        case 400...499: throw Failure.rejected(status: http.statusCode)
        default: throw Failure.unreachable
        }
    }
}

private final class RefuseRedirects: NSObject, URLSessionTaskDelegate, Sendable {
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
