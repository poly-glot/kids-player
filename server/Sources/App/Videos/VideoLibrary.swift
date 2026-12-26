import Vapor

actor VideoLibrary {
    private var videos: [Video]

    private let indexURL: URL
    private let mediaDirectory: URL
    private let uploadsDirectory: URL
    private let publish: @Sendable (PanelEvent) -> Void

    var all: [Video] { videos }

    init(directory: URL, publish: @escaping @Sendable (PanelEvent) -> Void) throws {
        self.publish = publish
        indexURL = directory.appendingPathComponent("videos.json")
        mediaDirectory = directory.appendingPathComponent("media", isDirectory: true)
        uploadsDirectory = directory.appendingPathComponent("uploads", isDirectory: true)

        let files = FileManager.default
        try? files.removeItem(at: uploadsDirectory)
        try files.createDirectory(at: mediaDirectory, withIntermediateDirectories: true)
        try files.createDirectory(at: uploadsDirectory, withIntermediateDirectories: true)

        guard files.fileExists(atPath: indexURL.path) else {
            videos = []
            return
        }

        videos = try JSONDecoder().decode([Video].self, from: Data(contentsOf: indexURL))
        publish(.videos(videos))
    }

    nonisolated func makeUploadURL() -> URL {
        uploadsDirectory.appendingPathComponent(UUID().uuidString)
    }

    func file(named filename: String) -> URL? {
        guard videos.contains(where: { $0.filename == filename || $0.thumbnail == filename }) else { return nil }

        return mediaDirectory.appendingPathComponent(filename)
    }

    func add(_ upload: URL, thumbnail: URL? = nil, title: String, duration: Double, size: Int64) throws -> Video {
        var video = Video(id: Video.makeID(title: title), title: title, duration: duration, size: size)
        try FileManager.default.moveItem(at: upload, to: mediaURL(for: video))

        if let thumbnail, (try? FileManager.default.moveItem(at: thumbnail, to: thumbnailURL(for: video))) != nil {
            video.thumbnail = video.thumbnailFilename
        }

        do {
            try replace(with: videos + [video])
        } catch {
            removeFiles(of: video)
            throw error
        }

        return video
    }

    func rename(_ id: String, to title: String) throws -> Video {
        let index = try index(of: id)
        var changed = videos
        changed[index].title = title
        try replace(with: changed)

        return changed[index]
    }

    func delete(_ id: String) throws {
        let index = try index(of: id)
        var remaining = videos
        let removed = remaining.remove(at: index)
        try replace(with: remaining)

        removeFiles(of: removed)
    }

    private func mediaURL(for video: Video) -> URL {
        mediaDirectory.appendingPathComponent(video.filename)
    }

    private func thumbnailURL(for video: Video) -> URL {
        mediaDirectory.appendingPathComponent(video.thumbnailFilename)
    }

    private func removeFiles(of video: Video) {
        try? FileManager.default.removeItem(at: mediaURL(for: video))
        try? FileManager.default.removeItem(at: thumbnailURL(for: video))
    }

    private func index(of id: String) throws -> Int {
        guard let index = videos.firstIndex(where: { $0.id == id }) else {
            throw Abort(.notFound, reason: "That video is no longer on the server.")
        }

        return index
    }

    private func replace(with changed: [Video]) throws {
        try JSONEncoder().encode(changed).write(to: indexURL, options: .atomic)
        videos = changed
        publish(.videos(videos))
    }
}
