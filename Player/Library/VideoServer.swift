import Foundation

nonisolated struct VideoServer {
    let address: ServerAddress
    let session: URLSession

    func videos() async throws -> [Video] {
        guard let url = address.videosURL else { throw URLError(.badURL) }

        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        let (data, response) = try await session.data(for: request, delegate: TransferDelegate(origin: url))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }

        var seenIDs: Set<String> = []

        return try JSONDecoder().decode([ListEntry].self, from: data)
            .compactMap(\.video)
            .filter { video in
                guard !video.id.isEmpty, video.duration.isFinite, video.duration >= 0, video.size > 0 else { return false }

                return seenIDs.insert(video.id).inserted
            }
    }

    func download(_ video: Video, onProgress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard let base = address.videosURL,
              let url = URL(string: video.url, relativeTo: base)?.absoluteURL,
              TransferDelegate.isAllowed(url, origin: base)
        else { throw URLError(.unsupportedURL) }

        let delegate = TransferDelegate(origin: base, expectedBytes: video.size, onProgress: onProgress)
        let (temporary, response) = try await session.download(from: url, delegate: delegate)
        let isComplete = (response as? HTTPURLResponse)?.statusCode == 200 && temporary.fileSize == video.size

        guard isComplete else {
            try? FileManager.default.removeItem(at: temporary)
            throw URLError(.badServerResponse)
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

nonisolated private final class TransferDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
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
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }

        let port = url.port ?? (scheme == "https" ? 443 : 80)

        return url.host()?.lowercased() == origin.host()?.lowercased() && port == origin.port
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
