import Vapor

struct VideoUpload {
    struct Ticket: Content {
        let id: UUID
        let url: String
    }

    private static let partBytes: Int64 = 16 * 1024 * 1024

    let library: VideoLibrary
    let maximumBytes: Int64
    let bucket: Bucket?

    func start(size: Int64, on request: Request) async throws -> Ticket {
        guard size <= maximumBytes else { throw tooLarge }

        let id = UUID()
        guard let bucket else { return Ticket(id: id, url: "/api/uploads/\(id.uuidString)") }

        let origin = request.headers.first(name: .origin)
        let url = try await bucket.uploadURL(for: VideoLibrary.uploadObject(for: id), size: size, origin: origin)

        return Ticket(id: id, url: url)
    }

    func receive(_ request: Request, as id: UUID) async throws {
        guard bucket == nil else { throw Abort(.notFound) }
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
        if let bucket { try await fetch(VideoLibrary.uploadObject(for: id), from: bucket, to: file, on: request) }

        guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
            throw Abort(.notFound, reason: "That upload did not reach the server.")
        }
        guard size <= maximumBytes else { throw tooLarge }

        let details = try await MP4File.checked(file, on: request.application.threadPool)

        return try await library.add(id, title: title, duration: details.duration, size: Int64(size))
    }

    private var tooLarge: Abort {
        Abort(.payloadTooLarge, reason: "That video is larger than the \(maximumBytes / 1_048_576) MB limit.")
    }

    private func fetch(_ object: String, from bucket: Bucket, to file: URL, on request: Request) async throws {
        guard let size = try await bucket.size(of: object) else { return }
        guard size <= maximumBytes else { throw tooLarge }

        let handle = try create(file)
        defer { try? handle.close() }

        for start in stride(from: 0, to: size, by: Int(Self.partBytes)) {
            let part = try await bucket.bytes(start..<min(start + Self.partBytes, size), of: object)
            try await write(part, to: handle, on: request)
        }
    }

    private func save(_ request: Request, to file: URL) async throws {
        let handle = try create(file)
        defer { try? handle.close() }
        var size: Int64 = 0

        for try await chunk in request.body {
            size += Int64(chunk.readableBytes)
            guard size <= maximumBytes else { throw tooLarge }

            try await write(chunk, to: handle, on: request)
        }
    }

    private func create(_ file: URL) throws -> FileHandle {
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            throw Abort(.insufficientStorage, reason: "The server could not store the video.")
        }

        return try FileHandle(forWritingTo: file)
    }

    private func write(_ chunk: ByteBuffer, to handle: FileHandle, on request: Request) async throws {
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
