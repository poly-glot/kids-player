import Foundation
import os

nonisolated struct LibraryFile {
    struct Contents: Codable {
        let videos: [Video]
        let profiles: [Profile]
        let activeProfileID: String
    }

    enum Loaded {
        case missing
        case contents(Contents)
        case unreadable
        case damaged
    }

    let url: URL

    func load() -> Loaded {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }

        let data: Data

        do {
            data = try Data(contentsOf: url)
        } catch {
            Log.library.error("Could not read the library file: \(error.logCode, privacy: .public)")
            return .unreadable
        }

        do {
            return .contents(try JSONDecoder().decode(Contents.self, from: data))
        } catch {
            Log.library.error("The library file is damaged: \(error.logCode, privacy: .public)")
            return .damaged
        }
    }

    func save(_ contents: Contents) throws {
        try JSONEncoder().encode(contents).write(to: url, options: .atomic)
    }

    func setAside() throws {
        let backup = url.deletingLastPathComponent().appending(path: "library-unreadable-\(UUID().uuidString).json")

        try FileManager.default.moveItem(at: url, to: backup)
    }
}
