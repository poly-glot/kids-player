import Vapor

actor VideoLibrary {
    static let mediaFolder = "media"
    static let uploadsFolder = "uploads"

    private var videos: [Video]

    private let indexURL: URL
    private let mediaDirectory: URL
    private let uploadsDirectory: URL
    private let publish: @Sendable (PanelEvent) -> Void

    var all: [Video] { videos }

    init(directory: URL, publish: @escaping @Sendable (PanelEvent) -> Void) throws {
        self.publish = publish
        indexURL = directory.appendingPathComponent("videos.json")
        mediaDirectory = directory.appendingPathComponent(Self.mediaFolder, isDirectory: true)
        uploadsDirectory = directory.appendingPathComponent(Self.uploadsFolder, isDirectory: true)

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

    nonisolated func uploadURL(for id: UUID) -> URL {
        uploadsDirectory.appendingPathComponent(id.uuidString)
    }

    func file(named filename: String) -> URL? {
        videos.first { $0.filename == filename }.map(mediaURL)
    }

    func add(_ upload: URL, title: String, duration: Double, size: Int64) throws -> Video {
        let video = Video(id: Video.makeID(title: title), title: title, duration: duration, size: size)
        let destination = mediaURL(for: video)
        try FileManager.default.moveItem(at: upload, to: destination)

        do {
            try replace(with: videos + [video])
        } catch {
            try? FileManager.default.removeItem(at: destination)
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

        try? FileManager.default.removeItem(at: mediaURL(for: removed))
    }

    private func mediaURL(for video: Video) -> URL {
        mediaDirectory.appendingPathComponent(video.filename)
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
