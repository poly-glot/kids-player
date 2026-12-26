import Vapor

struct VideoUpload {
    struct Ticket: Content {
        let id: UUID
        let url: String
    }

    let library: VideoLibrary
    let maximumBytes: Int64
    let bucket: String?

    func start(size: Int64, on request: Request) async throws -> Ticket {
        guard size <= maximumBytes else { throw tooLarge }

        let id = UUID()
        guard let bucket else { return Ticket(id: id, url: "/api/uploads/\(id.uuidString)") }

        let name = "\(VideoLibrary.uploadsFolder)/\(id.uuidString)"
        let url = try await BucketUpload(bucket: bucket).makeURL(for: name, size: size, on: request)

        return Ticket(id: id, url: url)
    }

    func receive(_ request: Request, as id: UUID) async throws {
        if let length = request.headers.first(name: .contentLength).flatMap(Int64.init), length > maximumBytes {
            throw tooLarge
        }

        let file = library.uploadURL(for: id)

        do {
            try await save(request, to: file)
        } catch {
            try? FileManager.default.removeItem(at: file)
            throw error
        }
    }

    func finish(_ id: UUID, title: String, on request: Request) async throws -> Video {
        let file = library.uploadURL(for: id)
        defer { try? FileManager.default.removeItem(at: file) }

        let title = try Video.validTitle(title)
        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            throw Abort(.notFound, reason: "That upload did not reach the server.")
        }
        guard size <= maximumBytes else { throw tooLarge }

        let details = try await MP4File.checked(file, on: request.application.threadPool)

        return try await library.add(file, title: title, duration: details.duration, size: Int64(size))
    }

    private var tooLarge: Abort {
        Abort(.payloadTooLarge, reason: "That video is larger than the \(maximumBytes / 1_048_576) MB limit.")
    }

    private func save(_ request: Request, to file: URL) async throws {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            throw Abort(.insufficientStorage, reason: "The server could not store the video.")
        }

        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        var size: Int64 = 0

        for try await chunk in request.body {
            size += Int64(chunk.readableBytes)
            guard size <= maximumBytes else { throw tooLarge }

            do {
                try await request.application.threadPool.runIfActive {
                    try handle.write(contentsOf: Data(chunk.readableBytesView))
                }
            } catch {
                request.logger.report(error: error)
                throw Abort(.insufficientStorage, reason: "The server could not store the video. Check its free space.")
            }
        }
    }
}
