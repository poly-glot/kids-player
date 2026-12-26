import Foundation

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

    func download(_ video: Video, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let base = route.address.videosURL,
              let url = URL(string: video.url, relativeTo: base)?.absoluteURL,
              TransferDelegate.isAllowed(url, origin: base)
        else { throw URLError(.unsupportedURL) }

        let delegate = TransferDelegate(origin: base, expectedBytes: video.size, onProgress: onProgress)
        let (temporary, response) = try await session.download(for: route.request(for: url), delegate: delegate)
        let isComplete = response.httpStatus == 200 && temporary.fileSize == video.size

        guard isComplete else {
            try? FileManager.default.removeItem(at: temporary)
            throw response.failure
        }

        return temporary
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
        video = try? Video(from: decoder)
    }
}

nonisolated final class TransferDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let origin: URL
    private let expectedBytes: Int64
    private let onProgress: (@Sendable (Double) -> Void)?
    private var observation: NSKeyValueObservation?

    init(origin: URL, expectedBytes: Int64 = 0, onProgress: (@Sendable (Double) -> Void)? = nil) {
        self.origin = origin
        self.expectedBytes = expectedBytes
        self.onProgress = onProgress
    }

    static func isAllowed(_ url: URL, origin: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == origin.scheme?.lowercased() else { return false }

        let defaultPort = scheme == "https" ? 443 : 80

        return url.host()?.lowercased() == origin.host()?.lowercased()
            && (url.port ?? defaultPort) == (origin.port ?? defaultPort)
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        guard let onProgress else { return }

        observation = task.observe(\.countOfBytesReceived) { [expectedBytes] task, _ in
            guard task.countOfBytesReceived <= expectedBytes else { return task.cancel() }

            onProgress(Double(task.countOfBytesReceived) / Double(expectedBytes))
        }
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
