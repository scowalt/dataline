import DatalineInstaller
import Foundation

final class ReleaseFeed: NSObject, URLSessionTaskDelegate {
    private static let releaseHost = "release-assets.githubusercontent.com"

    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard task.originalRequest?.url?.host == "github.com", request.url?.scheme == "https",
              request.url?.host == Self.releaseHost, request.url?.port == nil else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        let options = URLSessionConfiguration.ephemeral
        options.timeoutIntervalForRequest = 20
        options.timeoutIntervalForResource = 90
        options.httpCookieStorage = nil
        options.urlCredentialStorage = nil
        options.httpAdditionalHeaders = ["User-Agent": "dataline-updater"]
        let session = URLSession(configuration: options, delegate: self, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= limit else {
            throw Problem.damagedDownload
        }
        var data = Data()
        data.reserveCapacity(limit)
        for try await byte in bytes {
            guard data.count < limit else { throw Problem.damagedDownload }
            data.append(byte)
        }
        return data
    }
}
