import Foundation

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
        guard let data = try? Data(contentsOf: url) else { return .unreadable }
        guard let contents = try? JSONDecoder().decode(Contents.self, from: data) else { return .damaged }

        return .contents(contents)
    }

    func save(_ contents: Contents) throws {
        try JSONEncoder().encode(contents).write(to: url, options: .atomic)
    }

    func setAside() throws {
        let backup = url.deletingLastPathComponent().appending(path: "library-unreadable-\(UUID().uuidString).json")

        try FileManager.default.moveItem(at: url, to: backup)
    }
}
