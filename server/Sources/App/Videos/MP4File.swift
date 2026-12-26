import Vapor

struct MP4File {
    enum Problem: Error {
        case notMP4
        case incomplete
        case noDuration
    }

    private static let maximumBoxes = 100_000

    let duration: Double

    private struct Box {
        let type: String
        let content: Range<UInt64>
    }

    init(contentsOf url: URL) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        let length = try handle.seekToEnd()
        let boxes = try Self.boxes(in: 0..<length, of: handle)

        guard boxes.first?.type == "ftyp" else { throw Problem.notMP4 }
        guard let movie = boxes.first(where: { $0.type == "moov" }), boxes.contains(where: { $0.type == "mdat" }) else {
            throw Problem.incomplete
        }
        guard let header = try Self.boxes(in: movie.content, of: handle).first(where: { $0.type == "mvhd" }) else {
            throw Problem.incomplete
        }

        duration = try Self.duration(from: header, of: handle)
    }

    private static func boxes(in range: Range<UInt64>, of handle: FileHandle) throws -> [Box] {
        var boxes: [Box] = []
        var offset = range.lowerBound

        while range.upperBound - offset >= 8 {
            let box = try box(at: offset, limit: range.upperBound, of: handle, isFirst: boxes.isEmpty)
            boxes.append(box)
            guard boxes.count <= maximumBoxes else { throw Problem.incomplete }

            offset = box.content.upperBound
        }

        return boxes
    }

    private static func box(at offset: UInt64, limit: UInt64, of handle: FileHandle, isFirst: Bool) throws -> Box {
        let head = try read(8, at: offset, of: handle)
        let type = String(decoding: head.suffix(4), as: UTF8.self)
        var size = integer(head.prefix(4))
        var headerSize: UInt64 = 8

        if size == 1 {
            size = integer(try read(8, at: offset + 8, of: handle))
            headerSize = 16
        } else if size == 0 {
            size = limit - offset
        }

        guard size >= headerSize, size <= limit - offset else { throw isFirst ? Problem.notMP4 : Problem.incomplete }

        return Box(type: type, content: (offset + headerSize)..<(offset + size))
    }

    private static func duration(from header: Box, of handle: FileHandle) throws -> Double {
        let version = try read(1, at: header.content.lowerBound, of: handle)[0]
        let fields = version == 1 ? (offset: UInt64(20), size: 8) : (offset: UInt64(12), size: 4)
        let values = try read(4 + fields.size, at: header.content.lowerBound + fields.offset, of: handle)

        let timescale = integer(values.prefix(4))
        let units = integer(values.dropFirst(4))
        guard timescale > 0, units > 0 else { throw Problem.noDuration }

        let seconds = Double(units) / Double(timescale)
        guard seconds < 7 * 24 * 3600 else { throw Problem.noDuration }

        return seconds
    }

    private static func read(_ count: Int, at offset: UInt64, of handle: FileHandle) throws -> Data {
        try handle.seek(toOffset: offset)
        guard let data = try handle.read(upToCount: count), data.count == count else { throw Problem.incomplete }

        return data
    }

    private static func integer(_ bytes: Data) -> UInt64 {
        bytes.reduce(0) { $0 << 8 | UInt64($1) }
    }
}

extension MP4File {
    static func checked(_ file: URL, on threads: NIOThreadPool) async throws -> MP4File {
        do {
            return try await threads.runIfActive { try MP4File(contentsOf: file) }
        } catch Problem.incomplete {
            throw Abort(.unprocessableEntity, reason: "That MP4 is incomplete or damaged.")
        } catch Problem.noDuration {
            throw Abort(.unprocessableEntity, reason: "That MP4 does not say how long it is. Export it again and retry.")
        } catch {
            throw Abort(.unsupportedMediaType, reason: "That file is not an MP4 video.")
        }
    }
}
