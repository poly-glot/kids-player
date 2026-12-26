import Foundation
import Network
import Testing
@testable import Player

nonisolated final class StubServer: @unchecked Sendable {
    struct Response: Sendable {
        var status = "200 OK"
        var headers = ""
        var body = Data()
        var stalls = false
    }

    private let listener: NWListener
    private let lock = NSLock()
    private var routes: [String: Response] = [:]
    private var requests: [String: Int] = [:]
    private var held: [NWConnection] = []

    init() throws {
        listener = try NWListener(using: .tcp, on: .any)
    }

    func start() async throws -> ServerAddress {
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }

        let states = AsyncStream<NWListener.State> { continuation in
            listener.stateUpdateHandler = { continuation.yield($0) }
        }
        listener.start(queue: .global())

        for await state in states {
            if case .ready = state { break }
            if case let .failed(error) = state { throw error }
        }

        return try #require(ServerAddress(host: "127.0.0.1", port: Int(listener.port?.rawValue ?? 0)))
    }

    func stop() {
        listener.cancel()
        lock.withLock { held.forEach { $0.cancel() } }
    }

    func route(_ path: String, _ response: Response) {
        lock.withLock { routes[path] = response }
    }

    func requestCount(_ path: String) -> Int {
        lock.withLock { requests[path, default: 0] }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self, let data else { return }

            let words = String(decoding: data, as: UTF8.self).split(separator: " ")
            guard words.count > 1 else { return }

            let path = String(words[1])
            let response = lock.withLock {
                requests[path, default: 0] += 1
                held.append(connection)

                return routes[path] ?? Response(status: "404 Not Found")
            }
            let length = response.body.count + (response.stalls ? 1000 : 0)
            let head = "HTTP/1.1 \(response.status)\r\n\(response.headers)Content-Length: \(length)\r\nConnection: close\r\n\r\n"

            connection.send(content: Data(head.utf8) + response.body, isComplete: !response.stalls, completion: .contentProcessed { _ in })
        }
    }
}

struct LibraryStoreTests {
    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func video(_ id: String, size: Int = 4, url: String? = nil, duration: Double = 9) -> Video {
        Video(id: id, title: id, duration: duration, size: Int64(size), url: url ?? "/files/\(id)")
    }

    private func list(_ videos: [Video]) throws -> StubServer.Response {
        StubServer.Response(body: try JSONEncoder().encode(videos))
    }

    private func file(_ text: String) -> StubServer.Response {
        StubServer.Response(body: Data(text.utf8))
    }

    private func withServer(_ body: (StubServer, ServerAddress) async throws -> Void) async throws {
        let server = try StubServer()
        let address = try await server.start()
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: directory)
        }

        try await body(server, address)
    }

    @Test func syncDownloadsAndEverythingPersists() async throws {
        try await withServer { server, address in
            server.route("/videos", try list([video("a"), video("b", url: "files/b")]))
            server.route("/files/a", file("aaaa"))
            server.route("/files/b", file("bbbb"))
            let store = LibraryStore(directory: directory)

            async let first: Void = store.sync(from: address)
            async let second: Void = store.sync(from: address)
            _ = try await (first, second)

            #expect(server.requestCount("/videos") == 1)
            #expect(!store.isSyncing)
            #expect(store.downloadProgress.isEmpty)
            #expect(store.playlist.isEmpty)

            store.setVideo("a", included: true)
            store.setVideo("b", included: true)
            store.setVideo("ghost", included: true)
            store.moveVideos(from: [1], to: 0)
            store.setRepeatMode(.one)
            let added = store.addProfile(named: "  ")

            #expect(added.name == "New profile")
            #expect(store.activeProfile.id == "kids")

            let reloaded = LibraryStore(directory: directory)

            #expect(reloaded.videos == store.videos)
            #expect(reloaded.profiles == store.profiles)
            #expect(reloaded.activeProfile.repeatMode == .one)
            #expect(reloaded.playable.map(\.id) == ["b", "a"])
        }
    }

    @Test func mergeKeepsRemovedVideosAndDropsInvalidEntries() async throws {
        try await withServer { server, address in
            let store = LibraryStore(directory: directory)
            server.route("/files/a", file("aaaa"))
            server.route("/videos", try list([video("a")]))
            try await store.sync(from: address)

            server.route("/files/b", file("bbbb"))
            let entries = String(decoding: try JSONEncoder().encode([
                video("b"), video("b", size: 9), video(""), video("negative", duration: -1), video("empty", size: 0)
            ]), as: UTF8.self)
            server.route("/videos", file(#"[{"id":"broken"},"# + entries.dropFirst()))
            try await store.sync(from: address)

            #expect(store.videos.map(\.id) == ["a", "b"])
            #expect(store.video("b")?.size == 4)
            #expect(store.isDownloaded("a"))
            #expect(FileManager.default.fileExists(atPath: store.localURL(for: video("a")).path))
        }
    }

    @Test func wrongSizeIsRejectedAndOtherDownloadsContinue() async throws {
        try await withServer { server, address in
            let store = LibraryStore(directory: directory)
            server.route("/files/a", file("aaaa"))
            server.route("/videos", try list([video("a")]))
            try await store.sync(from: address)

            server.route("/videos", try list([video("a", size: 6), video("gone"), video("c")]))
            server.route("/files/a", file("short"))
            server.route("/files/c", file("cccc"))

            await #expect(throws: (any Error).self) { try await store.sync(from: address) }
            #expect(try Data(contentsOf: store.localURL(for: video("a"))) == Data("aaaa".utf8))
            #expect(store.isDownloaded("a"))
            #expect(store.isDownloaded("c"))
            #expect(store.downloadProgress.isEmpty)

            server.route("/files/a", file("aaaaaa"))
            try await store.download("a", from: address)

            #expect(try Data(contentsOf: store.localURL(for: video("a"))) == Data("aaaaaa".utf8))
        }
    }

    @Test func foreignAddressesAreRefused() async throws {
        try await withServer { server, address in
            let store = LibraryStore(directory: directory)
            server.route("/videos", try list([
                video("host", url: "http://192.0.2.1:\(address.port)/files/a"),
                video("port", url: "http://127.0.0.1:1/files/a"),
                video("scheme", url: "file:///etc/hosts"),
                video("redirect")
            ]))
            server.route("/files/redirect", .init(status: "302 Found", headers: "Location: http://localhost:\(address.port)/files/a\r\n"))
            server.route("/files/a", file("aaaa"))

            await #expect(throws: (any Error).self) { try await store.sync(from: address) }
            #expect(!store.videos.map(\.id).contains(where: store.isDownloaded))
            #expect(server.requestCount("/files/a") == 0)
        }
    }

    @Test(.timeLimit(.minutes(1))) func cancellingEveryWaiterCleansUpAndAllowsRetry() async throws {
        try await withServer { server, address in
            let store = LibraryStore(directory: directory)
            server.route("/videos", try list([video("a")]))
            await #expect(throws: (any Error).self) { try await store.sync(from: address) }

            server.route("/files/a", .init(body: Data("aa".utf8), stalls: true))
            let first = Task { try await store.download("a", from: address) }
            let second = Task { try await store.download("a", from: address) }
            while server.requestCount("/files/a") < 2 { try await Task.sleep(for: .milliseconds(10)) }
            #expect(store.downloadProgress["a"] != nil)

            first.cancel()
            second.cancel()

            await #expect(throws: (any Error).self) { try await first.value }
            await #expect(throws: (any Error).self) { try await second.value }
            #expect(store.downloadProgress.isEmpty)
            #expect(!store.isDownloaded("a"))

            server.route("/files/a", file("aaaa"))
            try await store.download("a", from: address)

            #expect(server.requestCount("/files/a") == 3)
            #expect(store.isDownloaded("a"))
        }
    }

    @Test func profileRules() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = LibraryStore(directory: directory)

        #expect(!store.selectProfile("nobody"))
        #expect(!store.deleteProfile("nobody"))

        let added = store.addProfile(named: " Gran ")
        store.renameProfile(added.id, to: "   ")

        #expect(store.profiles.last?.name == "Gran")
        #expect(store.selectProfile(added.id))
        #expect(store.deleteProfile(added.id))
        #expect(store.activeProfile.id == "kids")
        #expect(store.deleteProfile("kids"))
        #expect(!store.deleteProfile("me"))
        #expect(LibraryStore(directory: directory).profiles.map(\.id) == ["me"])
    }

    @Test func moveSkipsUnknownIDs() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let videos = String(decoding: try JSONEncoder().encode([video("a"), video("b")]), as: UTF8.self)
        let json = #"{"activeProfileID":"p","profiles":[{"id":"p","name":"P","videoIDs":["a","lost","b"],"repeatMode":"next"}],"videos":"# + videos + "}"
        try Data(json.utf8).write(to: directory.appending(path: "library.json"))
        let store = LibraryStore(directory: directory)

        store.moveVideos(from: [1], to: 0)

        #expect(store.activeProfile.videoIDs == ["b", "lost", "a"])
    }

    @Test func unreadableFileIsLeftAloneAndReported() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        let manifest = directory.appending(path: "library.json")
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: true)

        let store = LibraryStore(directory: directory)
        _ = store.addProfile(named: "New")

        #expect(store.hasSaveFailed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains("library.json"))
    }

    @Test func corruptFileIsPreserved() throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: directory.appending(path: "library.json"))

        let store = LibraryStore(directory: directory)
        _ = store.addProfile(named: "New")

        #expect(store.profiles.count == 3)
        let kept = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains("unreadable") }
        #expect(kept.count == 1)
        #expect(try String(contentsOf: directory.appending(path: kept.first ?? ""), encoding: .utf8) == "not json")
    }
}
