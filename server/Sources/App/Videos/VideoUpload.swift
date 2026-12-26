import Vapor

struct VideoUpload {
    let library: VideoLibrary
    let maximumBytes: Int64

    func receive(_ request: Request, title: String) async throws -> Video {
        if let length = request.headers.first(name: .contentLength).flatMap(Int64.init), length > maximumBytes {
            throw tooLarge
        }

        let file = library.makeUploadURL()
        defer { try? FileManager.default.removeItem(at: file) }

        let size = try await save(request, to: file)
        let details = try await MP4File.checked(file, on: request.application.threadPool)

        return try await library.add(file, title: title, duration: details.duration, size: size)
    }

    private var tooLarge: Abort {
        Abort(.payloadTooLarge, reason: "That video is larger than the \(maximumBytes / 1_048_576) MB limit.")
    }

    private func save(_ request: Request, to file: URL) async throws -> Int64 {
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

        return size
    }
}
