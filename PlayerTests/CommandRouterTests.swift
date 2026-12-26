import Foundation
import Testing

@testable import Player

private extension AppModel {
    func reply(to command: RemoteCommand) async -> RemoteReply {
        await router.reply(to: command, from: connection.server)
    }
}

nonisolated struct LoadIntentTests {
    private static let server = ServerAddress(host: "player.example", port: 443)
    private static let before = LoadIntent.World(
        loadNumber: 3,
        server: server,
        isOffline: false,
        profileID: "kids",
        playlist: ["a", "m"],
        currentVideoID: "a",
        isPlaying: false
    )

    private static func changed(_ change: (inout LoadIntent.World) -> Void) -> LoadIntent.World {
        var world = before
        change(&world)
        return world
    }

    @Test func aLoadIsWantedWhenNothingChanged() {
        #expect(LoadIntent(videoID: "m", before: Self.before).isStillWanted(in: Self.before))
    }

    @Test(arguments: [
        changed { $0.loadNumber = 4 },
        changed { $0.server = ServerAddress(host: "other.example", port: 443) },
        changed { $0.isOffline = true },
        changed { $0.profileID = "me" },
        changed { $0.playlist = ["a"] },
        changed { $0.currentVideoID = "other" }
    ])
    func aLoadIsDroppedWhenTheWorldMovedOn(now: LoadIntent.World) {
        #expect(!LoadIntent(videoID: "m", before: Self.before).isStillWanted(in: now))
    }

    @Test func aLoadSurvivesTheRequestedVideoBeingCued() {
        let now = Self.changed { $0.currentVideoID = "m" }

        #expect(LoadIntent(videoID: "m", before: Self.before).isStillWanted(in: now))
    }

    @Test func aLoadReplacesAVideoThatWasOnlyCuedWhileItWaited() {
        let empty = Self.changed { $0.currentVideoID = nil }
        let cued = Self.changed { $0.currentVideoID = "a" }
        let playing = Self.changed {
            $0.currentVideoID = "a"; $0.isPlaying = true
        }

        #expect(LoadIntent(videoID: "m", before: empty).isStillWanted(in: cued))
        #expect(!LoadIntent(videoID: "m", before: empty).isStillWanted(in: playing))
    }
}

@Suite(.serialized)
final class CommandRouterTests {
    private let fixture = LibraryFixture()

    deinit {
        fixture.remove()
    }

    private func video(_ id: String) -> Video {
        Video(id: id, title: id, duration: 2, size: 4, url: "/files/\(id)")
    }

    private func makeApp(saved: [String] = [], missing: [String] = [], kids: [String] = []) throws -> AppModel {
        try fixture.write(
            videos: (saved + missing).map(video),
            profiles: [Profile(id: "kids", name: "Kids", videoIDs: kids), Profile(id: "me", name: "Me")]
        )

        for id in saved {
            try fixture.save("abcd", for: video(id))
        }

        return AppModel(directory: fixture.directory, defaults: try #require(UserDefaults(suiteName: UUID().uuidString)), deviceName: "Den iPhone")
    }

    private func load(_ id: String, commandID: Int = 1) -> RemoteCommand {
        RemoteCommand(id: commandID, action: .load(videoID: id, position: 0, autoplay: true))
    }

    @Test(arguments: [RemoteCommand.Action.play, .pause, .seek(position: 3)])
    func transportNeedsAVideo(action: RemoteCommand.Action) async throws {
        let app = try makeApp()

        #expect(await app.reply(to: RemoteCommand(id: 5, action: action)) == .error(id: 5, .noVideo))
    }

    @Test(arguments: [RemoteCommand.Action.next, .previous])
    func steppingNeedsAPlaylist(action: RemoteCommand.Action) async throws {
        let app = try makeApp(missing: ["m"], kids: ["m"])

        #expect(await app.reply(to: RemoteCommand(id: 5, action: action)) == .error(id: 5, .emptyPlaylist))
    }

    @Test func loadRefusesVideosItCannotPlay() async throws {
        let app = try makeApp(saved: ["a", "b"], kids: ["a"])

        #expect(await app.reply(to: load("ghost")) == .error(id: 1, .unknownVideo))
        #expect(await app.reply(to: load("b")) == .error(id: 1, .notInProfile))
    }

    @Test func loadWithoutAServerCannotDownload() async throws {
        let app = try makeApp(missing: ["m"], kids: ["m"])

        #expect(await app.reply(to: load("m")) == .error(id: 1, .downloadFailed))
        #expect(await app.reply(to: RemoteCommand(id: 2, action: .sync)) == .error(id: 2, .syncFailed))
    }

    @Test func playIsRefusedForAVideoThatCannotPlay() async throws {
        let app = try makeApp(saved: ["a"], kids: ["a"])
        try await eventually { app.playback.hasFailed }

        #expect(await app.reply(to: RemoteCommand(id: 3, action: .play)) == .error(id: 3, .playbackFailed))
    }

    @Test func profileCommandsChangeTheProfileAndItsVideo() async throws {
        let app = try makeApp(saved: ["a"], kids: ["a"])

        #expect(await app.reply(to: RemoteCommand(id: 1, action: .setProfile(profileID: "nobody"))) == .error(id: 1, .unknownProfile))
        #expect(await app.reply(to: RemoteCommand(id: 2, action: .setProfile(profileID: "me"))) == .ok(id: 2))
        #expect(app.library.activeProfile.id == "me")
        #expect(app.playback.currentVideo == nil)
    }

    @Test func repeatCommandIsSavedOnTheActiveProfile() async throws {
        let app = try makeApp()

        #expect(await app.reply(to: RemoteCommand(id: 1, action: .setRepeat(mode: .one))) == .ok(id: 1))
        #expect(app.library.activeProfile.repeatMode == .one)
    }

    @Test func stateDescribesThePhone() async throws {
        let app = try makeApp(saved: ["a"], missing: ["m"], kids: ["a", "m"])
        let expected = PlayerState(
            profileId: "kids",
            profiles: [.init(id: "kids", name: "Kids"), .init(id: "me", name: "Me")],
            repeat: .next,
            videoId: "a",
            position: 0,
            duration: 2,
            playing: false,
            downloaded: ["a"]
        )

        #expect(await app.reply(to: RemoteCommand(id: 9, action: .getState)) == .state(id: 9, expected))
    }

    @Test func helloNamesThePhone() throws {
        let app = try makeApp()

        #expect(app.router.hello == .hello(device: "Den iPhone", state: app.router.state))
    }

    @Test(.timeLimit(.minutes(1))) func missingVideoIsDownloadedThenLoaded() async throws {
        let app = try makeApp(missing: ["m"], kids: ["m"])
        let server = try StubServer()
        app.connect(to: try await server.start())
        defer { app.connection.disconnect(); server.stop() }
        server.route("/files/m", .init(body: Data("abcd".utf8)))

        #expect(await app.reply(to: load("m")) == .ok(id: 1))
        #expect(app.playback.currentVideo?.id == "m")
    }

    @Test(.timeLimit(.minutes(1))) func videoRemovedFromPlaylistDuringDownloadDoesNotPlay() async throws {
        let app = try makeApp(missing: ["m"], kids: ["m"])
        let server = try StubServer()
        app.connect(to: try await server.start())
        defer { app.connection.disconnect(); server.stop() }
        server.route("/files/m", .init(body: Data("abcd".utf8)))

        let running = Task { await app.reply(to: load("m")) }
        while app.library.downloadProgress["m"] == nil { await Task.yield() }
        app.library.setVideo("m", included: false)

        #expect(await running.value == .error(id: 1, .superseded))
        #expect(app.playback.currentVideo == nil)
    }

    @Test(.timeLimit(.minutes(1))) func videoDoesNotStartAfterDisconnect() async throws {
        let app = try makeApp(missing: ["m"], kids: ["m"])
        let server = try StubServer()
        app.connect(to: try await server.start())
        defer { server.stop() }
        server.route("/files/m", .init(body: Data("abcd".utf8)))

        let running = Task { await app.reply(to: load("m")) }
        while app.library.downloadProgress["m"] == nil { await Task.yield() }
        app.connection.disconnect()

        #expect(await running.value == .error(id: 1, .superseded))
        #expect(!app.playback.isPlaying)
    }

    @Test func latestLoadWinsWhenIDsAreReused() async throws {
        let app = try makeApp(missing: ["old", "new"], kids: ["old", "new"])
        let server = try StubServer()
        app.connect(to: try await server.start())
        defer { app.connection.disconnect(); server.stop() }
        server.route("/files/old", .init(body: Data("abcd".utf8)))
        server.route("/files/new", .init(body: Data("abcd".utf8)))

        let first = Task { await app.reply(to: load("old")) }
        let second = Task { await app.reply(to: load("new")) }

        #expect(await first.value == .error(id: 1, .superseded))
        #expect(await second.value == .ok(id: 1))
        #expect(app.playback.currentVideo?.id == "new")
    }

    @Test func helloIsSentWhenTheSocketOpens() async throws {
        let app = try makeApp()
        let server = try await WebSocketServer.start()
        defer { app.connection.disconnect(); server.stop() }

        app.connect(to: try server.address)
        try await eventually { server.texts.count == 1 }

        #expect(server.replies.first?["type"] as? String == "hello")
        #expect(server.replies.first?["device"] as? String == "Den iPhone")
    }

    @Test func commandsFromTheSocketAreAnswered() async throws {
        let app = try makeApp()
        let server = try await WebSocketServer.start()
        defer { app.connection.disconnect(); server.stop() }
        app.connect(to: try server.address)
        try await eventually { server.texts.count == 1 }

        server.send(#"{"id":4,"type":"setRepeat","mode":"one"}"#)
        try await eventually { server.texts.count == 2 }

        #expect(server.replies.last?["type"] as? String == "ok")
        #expect(server.replies.last?["id"] as? Int == 4)
        #expect(app.library.activeProfile.repeatMode == .one)
    }

    @Test func replyNeverReachesAnotherServer() async throws {
        let app = try makeApp(missing: ["m"], kids: ["m"])
        let first = try await WebSocketServer.start(), second = try await WebSocketServer.start()
        defer { app.connection.disconnect(); first.stop(); second.stop() }

        app.connect(to: try first.address)
        try await eventually { first.texts.count == 1 }
        let old = try first.address
        let running = Task { await app.router.run(load("m", commandID: 7), from: old) }
        try await eventually { first.texts.contains { $0.contains("downloading") } }

        app.connect(to: try second.address)
        try await eventually { second.texts.count == 1 }
        first.stop()
        await running.value
        await app.router.run(RemoteCommand(id: 8, action: .getState), from: try second.address)
        try await eventually { second.texts.count == 2 }

        #expect(!second.texts.contains { $0.contains(#""id":7"#) })
    }
}

@Suite(.serialized)
final class AppModelTests {
    private let fixture = LibraryFixture()

    deinit {
        fixture.remove()
    }

    private func video(_ id: String) -> Video {
        Video(id: id, title: id, duration: 2, size: 4, url: "/files/\(id)")
    }

    private func makeApp(saved: [String], missing: [String] = [], kids: [String], me: [String] = []) throws -> AppModel {
        try fixture.write(
            videos: (saved + missing).map(video),
            profiles: [Profile(id: "kids", name: "Kids", videoIDs: kids), Profile(id: "me", name: "Me", videoIDs: me)]
        )

        for id in saved {
            try fixture.save("abcd", for: video(id))
        }

        return AppModel(directory: fixture.directory, defaults: try #require(UserDefaults(suiteName: UUID().uuidString)), deviceName: "Den iPhone")
    }

    @Test func launchCuesTheFirstPlayableVideoWithoutPlayingIt() throws {
        let app = try makeApp(saved: ["b"], missing: ["a"], kids: ["a", "b"])

        #expect(app.playback.currentVideo?.id == "b")
        #expect(!app.playback.isPlaying)
    }

    @Test func removingTheCurrentVideoMovesToTheNextOne() throws {
        let app = try makeApp(saved: ["a", "b"], kids: ["a", "b"])

        app.library.setVideo("a", included: false)

        #expect(app.playback.currentVideo?.id == "b")
    }

    @Test func switchingProfileSwitchesTheVideo() throws {
        let app = try makeApp(saved: ["a", "b"], kids: ["a"], me: ["b"])

        app.library.selectProfile("me")

        #expect(app.playback.currentVideo?.id == "b")
    }

    @Test func deletingTheActiveProfileFallsBackToTheNextProfile() throws {
        let app = try makeApp(saved: ["a", "b"], kids: ["a"], me: ["b"])

        app.library.deleteProfile("kids")

        #expect(app.library.activeProfile.id == "me")
        #expect(app.playback.currentVideo?.id == "b")
    }

    @Test func emptyingThePlaylistClearsThePlayer() throws {
        let app = try makeApp(saved: ["a"], kids: ["a"])

        app.library.setVideo("a", included: false)

        #expect(app.playback.currentVideo == nil)
    }

    @Test func aFinishedDownloadIsCuedWhenNothingIsLoaded() async throws {
        let app = try makeApp(saved: [], missing: ["m"], kids: ["m"])
        let server = try StubServer()
        let address = try await server.start()
        defer { server.stop() }
        server.route("/files/m", .init(body: Data("abcd".utf8)))

        try await app.library.download("m", from: address)

        #expect(app.playback.currentVideo?.id == "m")
        #expect(!app.playback.isPlaying)
    }

    @Test func choosingAVideoPlaysDownloadsOrAsksForAServer() async throws {
        let app = try makeApp(saved: ["a"], missing: ["m"], kids: ["a", "m"])
        let server = try StubServer()
        let address = try await server.start()
        defer { app.connection.disconnect(); server.stop() }
        server.route("/files/m", .init(stalls: true))

        #expect(app.choice(for: video("a")) == .play)
        #expect(app.choice(for: video("m")) == .needsServer)

        app.connect(to: address)
        #expect(app.choice(for: video("m")) == .download(from: address))

        let download = Task { try await app.library.download("m", from: address) }
        try await eventually { server.requestCount("/files/m") == 1 }
        #expect(app.choice(for: video("m")) == .alreadyDownloading)
        download.cancel()
    }

    @Test func connectingToAnotherServerStopsTheOldSync() async throws {
        let app = try makeApp(saved: [], kids: [])
        let slow = try StubServer(), other = try StubServer()
        let slowAddress = try await slow.start(), otherAddress = try await other.start()
        defer { app.connection.disconnect(); slow.stop(); other.stop() }
        slow.route("/videos", .init(body: try JSONEncoder().encode([video("slow"), video("stuck"), video("later")])))
        slow.route("/files/slow", .init(stalls: true))
        slow.route("/files/stuck", .init(stalls: true))

        let running = Task { try await app.library.sync(from: slowAddress) }
        try await eventually { slow.requestCount("/files/slow") + slow.requestCount("/files/stuck") == 2 }
        app.connect(to: otherAddress)

        await #expect(throws: (any Error).self) { try await running.value }
        #expect(!app.library.isSyncing)
        #expect(slow.requestCount("/files/later") == 0)
    }
}
