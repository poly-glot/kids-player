import Vapor

actor VideoLibrary {
    static let mediaFolder = "media"
    static let uploadsFolder = "uploads"

    private static let checksFolder = "checks"
    private static let indexName = "videos.json"

    private var videos: [Video] = []
    private var lastUpdate: Task<Void, Never>?

    private let bucket: Bucket?
    private let indexURL: URL
    private let mediaDirectory: URL
    private let uploadsDirectory: URL
    private let publish: @Sendable (PanelEvent) -> Void

    var all: [Video] { videos }

    init(directory: URL, bucket: Bucket?, publish: @escaping @Sendable (PanelEvent) -> Void) async throws {
        self.bucket = bucket
        self.publish = publish
        indexURL = directory.appendingPathComponent(Self.indexName)
        mediaDirectory = directory.appendingPathComponent(Self.mediaFolder, isDirectory: true)
        uploadsDirectory = directory.appendingPathComponent(bucket == nil ? Self.uploadsFolder : Self.checksFolder, isDirectory: true)

        let files = FileManager.default
        try? files.removeItem(at: uploadsDirectory)
        try files.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try files.createDirectory(at: uploadsDirectory, withIntermediateDirectories: true)

        guard let index = try await storedIndex() else { return }

        videos = try JSONDecoder().decode([Video].self, from: index)
        publish(.videos(videos))
    }

    static func uploadObject(for id: UUID) -> String {
        "\(uploadsFolder)/\(id.uuidString)"
    }

    static func mediaObject(for video: Video) -> String {
        "\(mediaFolder)/\(video.filename)"
    }

    nonisolated func uploadURL(for id: UUID) -> URL {
        uploadsDirectory.appendingPathComponent(id.uuidString)
    }

    func file(named filename: String) -> URL? {
        videos.first { $0.filename == filename }.map(mediaURL)
    }

    func add(_ upload: UUID, title: String, duration: Double, size: Int64) async throws -> Video {
        let video = Video(id: Video.makeID(title: title), title: title, duration: duration, size: size)
        try await keep(upload, as: video)

        do {
            try await update { $0.append(video) }
        } catch {
            try? await removeMedia(of: video)
            throw error
        }

        return video
    }

    func rename(_ id: String, to title: String) async throws -> Video {
        try await update { videos in
            let index = try Self.index(of: id, in: videos)
            videos[index].title = title

            return videos[index]
        }
    }

    func delete(_ id: String) async throws {
        let removed = try await update { videos in
            videos.remove(at: try Self.index(of: id, in: videos))
        }

        try? await removeMedia(of: removed)
    }

    private func mediaURL(for video: Video) -> URL {
        mediaDirectory.appendingPathComponent(video.filename)
    }

    private func keep(_ upload: UUID, as video: Video) async throws {
        guard let bucket else {
            return try FileManager.default.moveItem(at: uploadURL(for: upload), to: mediaURL(for: video))
        }

        try await bucket.move(Self.uploadObject(for: upload), to: Self.mediaObject(for: video))
    }

    private func removeMedia(of video: Video) async throws {
        guard let bucket else { return try FileManager.default.removeItem(at: mediaURL(for: video)) }

        try await bucket.delete(Self.mediaObject(for: video))
    }

    private static func index(of id: String, in videos: [Video]) throws -> Int {
        guard let index = videos.firstIndex(where: { $0.id == id }) else {
            throw Abort(.notFound, reason: "That video is no longer on the server.")
        }

        return index
    }

    private func storedIndex() async throws -> Data? {
        if let bucket { return try await bucket.contents(of: Self.indexName) }
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return nil }

        return try Data(contentsOf: indexURL)
    }

    private func store(_ index: Data) async throws {
        guard let bucket else { return try index.write(to: indexURL, options: .atomic) }

        try await bucket.store(index, as: Self.indexName)
    }

    private func update<Outcome: Sendable>(
        _ change: @escaping @Sendable (inout [Video]) throws -> Outcome
    ) async throws -> Outcome {
        let previous = lastUpdate
        let update = Task {
            await previous?.value

            var changed = videos
            let outcome = try change(&changed)
            try await store(JSONEncoder().encode(changed))
            videos = changed
            publish(.videos(videos))

            return outcome
        }
        lastUpdate = Task { _ = await update.result }

        return try await update.value
    }
}
