import Foundation
import os

nonisolated struct VideoServer {
    let route: ServerRoute
    let session: URLSession

    func videos() async throws -> [Video] {
        let data = try await route.data(from: route.address.videosURL, session: session)
        var seenIDs: Set<String> = []

        return try JSONDecoder().decode([ListEntry].self, from: data)
            .compactMap(\.video)
            .filter { video in
                guard !video.id.isEmpty, video.duration.isFinite, video.duration >= 0, video.size > 0 else { return false }

                return seenIDs.insert(video.id).inserted
            }
    }

    func request(for video: Video) throws -> URLRequest {
        guard let base = route.address.videosURL,
            let url = URL(string: video.url, relativeTo: base)?.absoluteURL
        else { throw URLError(.unsupportedURL) }

        if TransferDelegate.isAllowed(url, origin: base) { return route.request(for: url) }
        guard url.scheme?.lowercased() == "https" else { throw URLError(.unsupportedURL) }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false

        return request
    }
}

extension URL {
    nonisolated var fileSize: Int64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: path)

        return (attributes?[.size] as? NSNumber)?.int64Value
    }
}

nonisolated private struct ListEntry: Decodable {
    let video: Video?

    init(from decoder: any Decoder) throws {
        do {
            video = try Video(from: decoder)
        } catch {
            Log.library.error("Skipped an unreadable entry in the server's video list")
            video = nil
        }
    }
}

nonisolated final class TransferDelegate: NSObject, URLSessionTaskDelegate {
    private let origin: URL

    init(origin: URL) {
        self.origin = origin
    }

    static func isAllowed(_ url: URL, origin: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == origin.scheme?.lowercased() else { return false }

        let defaultPort = scheme == "https" ? 443 : 80

        return url.host()?.lowercased() == origin.host()?.lowercased()
            && (url.port ?? defaultPort) == (origin.port ?? defaultPort)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        guard let url = request.url, Self.isAllowed(url, origin: origin) else { return nil }

        return request
    }
}
