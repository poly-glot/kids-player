import Foundation
import Testing
@testable import Player

@Suite(.serialized)
struct CommandRouterTests {
    private struct Manifest: Encodable {
        let videos: [Video]
        let profiles: [Profile]
        let activeProfileID: String
    }

    private struct Rig {
        let library: LibraryStore
        let playback: PlaybackController
        let connection: RemoteConnection
        let router: CommandRouter
    }

    private let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    private func video(_ id: String, size: Int64 = 4) -> Video {
        Video(id: id, title: id, duration: 2, size: size, url: "/files/\(id)")
    }

    private func makeRig(saved: [String] = [], missing: [String] = [], kids: [String]) throws -> Rig {
        let folder = directory.appending(path: "Videos")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        for id in saved {
            try Data("abcd".utf8).write(to: folder.appending(path: video(id).localFilename))
        }

        let manifest = Manifest(
            videos: (saved + missing).map { video($0) },
            profiles: [Profile(id: "kids", name: "Kids", videoIDs: kids), Profile(id: "me", name: "Me")],
            activeProfileID: "kids"
        )
        try JSONEncoder().encode(manifest).write(to: directory.appending(path: "library.json"))

        let library = LibraryStore(directory: directory)
        let playback = PlaybackController(library: library)
        let connection = RemoteConnection(defaults: try #require(UserDefaults(suiteName: UUID().uuidString)))
        let router = CommandRouter(library: library, playback: playback, connection: connection)

        return Rig(library: library, playback: playback, connection: connection, router: router)
    }

    private func load(_ id: String, commandID: Int = 1) -> RemoteCommand {
        RemoteCommand(id: commandID, action: .load(videoID: id, position: 0, autoplay: false))
    }

    @Test func wrongSizeInListKeepsSavedVideoPlayable() async throws {
        let rig = try makeRig(saved: ["a"], kids: ["a"])
        let server = try StubServer()
        let address = try await server.start()
        defer { server.stop() }
        server.route("/videos", .init(body: try JSONEncoder().encode([video("a", size: 1)])))

        try? await rig.library.sync(from: address)

        #expect(rig.library.playable.count == 1)
        #expect(LibraryStore(directory: directory).playable.count == 1)
    }

    @Test func syncFromAnotherServerReplacesTheRunningOne() async throws {
        let rig = try makeRig(kids: [])
        let slow = try StubServer(), quick = try StubServer()
        let slowAddress = try await slow.start(), quickAddress = try await quick.start()
        defer { slow.stop(); quick.stop() }
        slow.route("/videos", .init(body: try JSONEncoder().encode([video("slow")])))
        slow.route("/files/slow", .init(stalls: true))
        quick.route("/videos", .init(body: try JSONEncoder().encode([video("quick")])))
        quick.route("/files/quick", .init(body: Data("abcd".utf8)))

        let first = Task { try await rig.library.sync(from: slowAddress) }
        try await eventually { slow.requestCount("/files/slow") == 1 }
        try await rig.library.sync(from: quickAddress)

        #expect(rig.library.isDownloaded("quick"))
        #expect(!rig.library.isSyncing)
        await #expect(throws: (any Error).self) { try await first.value }
    }

    @Test(.timeLimit(.minutes(1))) func videoRemovedFromPlaylistDuringDownloadDoesNotPlay() async throws {
        let rig = try makeRig(missing: ["m"], kids: ["m"])
        let server = try StubServer()
        rig.connection.connect(to: try await server.start())
        defer { rig.connection.disconnect(); server.stop() }
        server.route("/files/m", .init(body: Data("abcd".utf8)))

        let running = Task { await rig.router.run(load("m")) }
        while rig.library.downloadProgress["m"] == nil { await Task.yield() }
        rig.library.setVideo("m", included: false)
        await running.value

        #expect(rig.playback.currentVideo == nil)
    }

    @Test(.timeLimit(.minutes(1))) func videoDoesNotStartAfterDisconnect() async throws {
        let rig = try makeRig(missing: ["m"], kids: ["m"])
        let server = try StubServer()
        rig.connection.connect(to: try await server.start())
        defer { server.stop() }
        server.route("/files/m", .init(body: Data("abcd".utf8)))

        let running = Task { await rig.router.run(load("m")) }
        while rig.library.downloadProgress["m"] == nil { await Task.yield() }
        rig.connection.disconnect()
        await running.value

        #expect(rig.playback.currentVideo == nil)
    }

    @Test(.timeLimit(.minutes(1))) func playIsRefusedForAVideoThatCannotPlay() async throws {
        let rig = try makeRig(saved: ["a"], kids: ["a"])
        let server = try await WebSocketServer.start()
        defer { rig.connection.disconnect(); server.stop() }
        rig.connection.connect(to: try server.address)
        try await eventually { server.texts.count == 1 }

        rig.playback.load(video("a"), autoplay: false)
        try await eventually { rig.playback.failureMessage != nil }
        await rig.router.run(RemoteCommand(id: 3, action: .play))

        try await eventually { server.texts.contains { $0.contains("playback_failed") } }
    }

    @Test func switchingServerStopsTheOldSync() async throws {
        let rig = try makeRig(kids: [])
        let slow = try StubServer(), other = try StubServer()
        let slowAddress = try await slow.start(), otherAddress = try await other.start()
        defer { slow.stop(); other.stop() }
        slow.route("/videos", .init(body: try JSONEncoder().encode([video("slow"), video("stuck"), video("later")])))
        slow.route("/files/slow", .init(stalls: true))
        slow.route("/files/stuck", .init(stalls: true))

        let running = Task { try await rig.library.sync(from: slowAddress) }
        try await eventually { slow.requestCount("/files/slow") + slow.requestCount("/files/stuck") == 2 }
        rig.library.cancelTransfers(notFrom: otherAddress)

        await #expect(throws: (any Error).self) { try await running.value }
        #expect(!rig.library.isSyncing)
        #expect(slow.requestCount("/files/later") == 0)
    }

    @Test func latestLoadWinsWhenIDsAreReused() async throws {
        let rig = try makeRig(missing: ["old", "new"], kids: ["old", "new"])
        let server = try StubServer()
        rig.connection.connect(to: try await server.start())
        defer { rig.connection.disconnect(); server.stop() }
        server.route("/files/old", .init(body: Data("abcd".utf8)))
        server.route("/files/new", .init(body: Data("abcd".utf8)))

        let first = Task { await rig.router.run(load("old")) }
        let second = Task { await rig.router.run(load("new")) }
        await first.value
        await second.value

        #expect(rig.playback.currentVideo?.id == "new")
    }

    @Test func replyNeverReachesAnotherServer() async throws {
        let rig = try makeRig(missing: ["m"], kids: ["m"])
        let first = try await WebSocketServer.start(), second = try await WebSocketServer.start()
        defer { rig.connection.disconnect(); first.stop(); second.stop() }

        rig.connection.connect(to: try first.address)
        try await eventually { first.texts.count == 1 }
        let running = Task { await rig.router.run(load("m", commandID: 7)) }
        try await eventually { first.texts.contains { $0.contains("downloading") } }

        rig.connection.connect(to: try second.address)
        try await eventually { second.texts.count == 1 }
        first.stop()
        await running.value
        await rig.router.run(RemoteCommand(id: 8, action: .getState))
        try await eventually { second.texts.count == 2 }

        #expect(!second.texts.contains { $0.contains(#""id":7"#) })
    }

    @Test func downloadFromAnotherServerReplacesTheStalledOne() async throws {
        let rig = try makeRig(missing: ["m"], kids: ["m"])
        let stalled = try StubServer(), working = try StubServer()
        let stalledAddress = try await stalled.start(), workingAddress = try await working.start()
        defer { stalled.stop(); working.stop() }
        stalled.route("/files/m", .init(stalls: true))
        working.route("/files/m", .init(body: Data("abcd".utf8)))
        working.route("/videos", .init(body: try JSONEncoder().encode([video("m")])))
        stalled.route("/videos", .init(body: try JSONEncoder().encode([video("m")])))

        let firstSync = Task { try await rig.library.sync(from: stalledAddress) }
        let firstLoad = Task { try await rig.library.download("m", from: stalledAddress) }
        try await eventually { stalled.requestCount("/files/m") == 1 }
        try await rig.library.sync(from: workingAddress)

        #expect(rig.library.isDownloaded("m"))
        await #expect(throws: (any Error).self) { try await firstSync.value }
        await #expect(throws: (any Error).self) { try await firstLoad.value }
    }

    @Test(.timeLimit(.minutes(1))) func requestedVideoReplacesOneThatWasOnlyCued() async throws {
        let rig = try makeRig(saved: ["a"], missing: ["m"], kids: ["a", "m"])
        let server = try StubServer()
        rig.connection.connect(to: try await server.start())
        defer { rig.connection.disconnect(); server.stop() }
        server.route("/files/m", .init(body: Data("abcd".utf8)))

        let running = Task { await rig.router.run(load("m")) }
        while rig.library.downloadProgress["m"] == nil { await Task.yield() }
        rig.playback.load(video("a"), autoplay: false)
        await running.value

        #expect(rig.playback.currentVideo?.id == "m")
    }
}
