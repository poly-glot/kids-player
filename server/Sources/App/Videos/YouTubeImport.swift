import Vapor

struct YouTubeImport: Sendable {
    struct Outcome: Codable {
        var title: String?
        var reason: String?
    }

    private static let formats = "bv*[vcodec^=avc1][height<=1080]+ba[ext=m4a]/b[ext=mp4][vcodec^=avc1]"
    private static let missingToolStatus: Int32 = 127
    private static let longestReason = 200
    private static let outcomeName = "outcome.json"
    private static let thumbnailName = "video.jpg"
    private static let videoName = "video.mp4"

    let deliveries: URL
    let maximumBytes: Int64
    let threads: NIOThreadPool

    func download(_ id: YouTubeID) async {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let delivery = deliveries.appendingPathComponent(scratch.lastPathComponent)
        var outcome = Outcome()

        defer { try? files.removeItem(at: scratch) }

        do {
            try files.createDirectory(at: scratch, withIntermediateDirectories: true)
            try files.createDirectory(at: delivery, withIntermediateDirectories: true)

            outcome.title = try await fetch(id, into: scratch)

            try files.copyItem(at: scratch.appendingPathComponent(Self.videoName), to: delivery.appendingPathComponent(Self.videoName))
            try? files.copyItem(
                at: scratch.appendingPathComponent(Self.thumbnailName),
                to: delivery.appendingPathComponent(Self.thumbnailName)
            )
        } catch {
            outcome.reason = (error as? Abort)?.reason ?? "The server could not store the video."
        }

        try? JSONEncoder().encode(outcome).write(to: delivery.appendingPathComponent(Self.outcomeName))
    }

    func collect(into library: VideoLibrary, publish: @Sendable (PanelEvent) -> Void) async {
        let files = FileManager.default
        let waiting = (try? files.contentsOfDirectory(at: deliveries, includingPropertiesForKeys: nil)) ?? []

        for delivery in waiting {
            guard let data = try? Data(contentsOf: delivery.appendingPathComponent(Self.outcomeName)),
                  let outcome = try? JSONDecoder().decode(Outcome.self, from: data)
            else { continue }

            do {
                let video = try await add(outcome, from: delivery, to: library)
                publish(.importFinished(title: video.title, reason: nil))
            } catch {
                publish(.importFinished(title: nil, reason: (error as? Abort)?.reason ?? "The server could not store the video."))
            }

            try? files.removeItem(at: delivery)
        }
    }

    private func add(_ outcome: Outcome, from delivery: URL, to library: VideoLibrary) async throws -> Video {
        if let reason = outcome.reason { throw Abort(.badGateway, reason: reason) }

        let file = delivery.appendingPathComponent(Self.videoName)
        let details = try await MP4File.checked(file, on: threads)
        let title = try Video.validTitle(String((outcome.title ?? "").prefix(Video.longestTitle)))

        return try await library.add(
            file,
            thumbnail: delivery.appendingPathComponent(Self.thumbnailName),
            title: title,
            duration: details.duration,
            size: size(of: file) ?? 0
        )
    }

    private func fetch(_ id: YouTubeID, into folder: URL) async throws -> String {
        let fetched = try await Subprocess.run(arguments(for: id, folder: folder), on: threads)
        guard fetched.status == 0, let size = size(of: folder.appendingPathComponent(Self.videoName)) else {
            throw failure(fetched)
        }
        guard size <= maximumBytes else {
            throw Abort(.payloadTooLarge, reason: "That video is larger than the \(maximumBytes / 1_048_576) MB limit.")
        }

        return fetched.output
    }

    private func arguments(for id: YouTubeID, folder: URL) -> [String] {
        [
            "yt-dlp", "--no-playlist", "--no-warnings", "--no-progress",
            "--format", Self.formats, "--merge-output-format", "mp4",
            "--write-thumbnail", "--convert-thumbnails", "jpg",
            "--output", "\(folder.path)/video.%(ext)s",
            "--print", "after_move:title",
            id.watchURL,
        ]
    }

    private func size(of file: URL) -> Int64? {
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)

        return (attributes?[.size] as? NSNumber)?.int64Value
    }

    private func failure(_ fetched: Subprocess.Result) -> Abort {
        if fetched.status == Self.missingToolStatus {
            return Abort(.serviceUnavailable, reason: "Install yt-dlp and ffmpeg on the server to import from YouTube.")
        }

        let detail = fetched.errors.split(whereSeparator: \.isNewline).last.map { String($0.prefix(Self.longestReason)) }

        return Abort(.badGateway, reason: detail ?? "YouTube did not give the video.")
    }
}

public func importFromYouTube(_ source: String, settings: Settings) async throws {
    guard let id = YouTubeID(source) else { throw Abort(.unprocessableEntity, reason: "That is not a YouTube link or video ID.") }

    await settings.youTubeImport(on: .singleton).download(id)
}

extension Settings {
    func youTubeImport(on threads: NIOThreadPool) -> YouTubeImport {
        YouTubeImport(
            deliveries: dataDirectory.appendingPathComponent("imports", isDirectory: true),
            maximumBytes: maximumUploadBytes,
            threads: threads
        )
    }
}
