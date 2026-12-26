import Foundation
import Testing

@testable import Player

struct LibraryStoreTests {
    private let fixture = LibraryFixture()

    private var directory: URL { fixture.directory }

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
            fixture.remove()
        }

        try await body(server, address)
    }

    @Test func simultaneousSyncsShareOneRequest() async throws {
        try await withServer { server, address in
            server.route("/videos", try list([video("a"), video("b", url: "files/b")]))
            server.route("/files/a", file("aaaa"))
            server.route("/files/b", file("bbbb"))
            let store = LibraryStore(directory: directory)

            async let first: Void = store.sync(from: address)
            async let second: Void = store.sync(from: address)
            _ = try await (first, second)

            #expect(server.requestCount("/videos") == 1)
            #expect(store.videos.map(\.id).allSatisfy(store.isDownloaded))
            #expect(!store.isSyncing)
            #expect(store.downloadProgress.isEmpty)
        }
    }

    @Test func syncedVideosJoinNoPlaylistUntilAdded() async throws {
        try await withServer { server, address in
            server.route("/videos", try list([video("a")]))
            server.route("/files/a", file("aaaa"))
            let store = LibraryStore(directory: directory)

            try await store.sync(from: address)

            #expect(store.playlist.isEmpty)
        }
    }

    @Test func playlistEditsSurviveRelaunch() throws {
        defer { fixture.remove() }
        try fixture.write(videos: [video("a"), video("b")], profiles: Profile.starters)
        try fixture.save("aaaa", for: video("a"))
        try fixture.save("bbbb", for: video("b"))
        let store = LibraryStore(directory: directory)

        store.setVideo("a", included: true)
        store.setVideo("b", included: true)
        store.setVideo("ghost", included: true)
        store.moveVideos(from: [1], to: 0)
        store.setRepeatMode(.one)
        let reloaded = LibraryStore(directory: directory)

        #expect(reloaded.profiles == store.profiles)
        #expect(reloaded.activeProfile.repeatMode == .one)
        #expect(reloaded.playable.map(\.id) == ["b", "a"])
    }

    @Test func listWithAWrongSizeKeepsTheSavedVideoPlayable() async throws {
        try await withServer { server, address in
            try fixture.write(videos: [video("a")], profiles: [Profile(id: "kids", name: "Kids", videoIDs: ["a"])])
            try fixture.save("aaaa", for: video("a"))
            server.route("/videos", try list([video("a", size: 1)]))
            let store = LibraryStore(directory: directory)

            await #expect(throws: (any Error).self) { try await store.sync(from: address) }

            #expect(store.playable.map(\.id) == ["a"])
            #expect(LibraryStore(directory: directory).playable.map(\.id) == ["a"])
        }
    }

    @Test func syncFromAnotherServerReplacesTheRunningOne() async throws {
        try await withServer { slow, slowAddress in
            let quick = try StubServer()
            let quickAddress = try await quick.start()
            defer { quick.stop() }
            slow.route("/videos", try list([video("slow")]))
            slow.route("/files/slow", .init(stalls: true))
            quick.route("/videos", try list([video("quick")]))
            quick.route("/files/quick", file("abcd"))
            let store = LibraryStore(directory: directory)

            let first = Task { try await store.sync(from: slowAddress) }
            try await eventually { slow.requestCount("/files/slow") == 1 }
            try await store.sync(from: quickAddress)

            #expect(store.isDownloaded("quick"))
            #expect(!store.isSyncing)
            await #expect(throws: (any Error).self) { try await first.value }
        }
    }

    @Test func downloadFromAnotherServerReplacesTheStalledOne() async throws {
        try await withServer { stalled, stalledAddress in
            let working = try StubServer()
            let workingAddress = try await working.start()
            defer { working.stop() }
            stalled.route("/videos", try list([video("m")]))
            stalled.route("/files/m", .init(stalls: true))
            working.route("/videos", try list([video("m")]))
            working.route("/files/m", file("abcd"))
            let store = LibraryStore(directory: directory)

            let firstSync = Task { try await store.sync(from: stalledAddress) }
            try await eventually { stalled.requestCount("/files/m") == 1 }
            try await store.sync(from: workingAddress)

            #expect(store.isDownloaded("m"))
            await #expect(throws: (any Error).self) { try await firstSync.value }
        }
    }

    @Test func playableChangesAreAnnouncedOnce() async throws {
        try await withServer { server, address in
            try fixture.write(videos: [video("a")], profiles: [Profile(id: "kids", name: "Kids", videoIDs: ["a"])])
            server.route("/files/a", file("aaaa"))
            let store = LibraryStore(directory: directory)
            var announcements = 0
            store.onPlayableChange = { announcements += 1 }

            try await store.download("a", from: address)
            store.setRepeatMode(.one)
            #expect(announcements == 1)

            store.setVideo("a", included: false)
            #expect(announcements == 2)
        }
    }

    @Test func mergeKeepsRemovedVideosAndDropsInvalidEntries() async throws {
        try await withServer { server, address in
            let store = LibraryStore(directory: directory)
            server.route("/files/a", file("aaaa"))
            server.route("/videos", try list([video("a")]))
            try await store.sync(from: address)

            server.route("/files/b", file("bbbb"))
            let entries = String(
                decoding: try JSONEncoder().encode([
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
            server.route(
                "/videos",
                try list([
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
            try await eventually { server.requestCount("/files/a") == 2 }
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

    @Test func aDownloadRefusedForAnEndedSessionIsRetriedOnceWithANewOne() async throws {
        try await withServer { server, address in
            let passwords = PasswordStore(service: UUID().uuidString)
            defer { passwords.remove("secret", for: address.host) }
            let access = ServerAccess(passwords: passwords) { _ in true }
            #expect(access.setPassword("secret", for: address))
            server.route(
                "/api/session",
                .init(status: "204 No Content", headers: "Set-Cookie: __session=old; Path=/\r\n"),
                .init(status: "204 No Content", headers: "Set-Cookie: __session=new; Path=/\r\n")
            )
            server.route("/info", .init(body: try JSONEncoder().encode(ServerInfo(app: "player-server", name: "Den"))))
            server.route("/files/a", .init(status: "401 Unauthorized"), file("aaaa"))
            try fixture.write(videos: [video("a")], profiles: Profile.starters)
            let store = LibraryStore(directory: directory, access: access)

            try await store.download("a", from: address)

            #expect(store.isDownloaded("a"))
            #expect(server.cookies("/files/a") == ["__session=old", "__session=new"])
        }
    }

    @Test(.timeLimit(.minutes(1))) func backgroundTimeLastsUntilTheNextDownloadIsRunning() async throws {
        try await withServer { server, address in
            server.route("/videos", try list([video("a"), video("b"), video("c")]))
            server.route("/files/a", file("aaaa"))
            server.route("/files/b", file("bbbb"))
            server.route("/files/c", .init(stalls: true))
            let store = LibraryStore(directory: directory)
            let sync = Task { try await store.sync(from: address) }
            var hasFinished = false
            let events = Task {
                await store.finishBackgroundEvents()
                hasFinished = true
            }
            try await eventually { server.requestCount("/files/c") == 1 && store.isDownloaded("a") && store.isDownloaded("b") }
            #expect(!hasFinished)

            let downloader = try #require(store.downloader)
            downloader.urlSessionDidFinishEvents(forBackgroundURLSession: downloader.session)
            await events.value

            #expect(store.isSyncing)
            #expect(downloader.waiterCount == 1)
            store.cancelTransfers(notFrom: nil)
            await #expect(throws: (any Error).self) { try await sync.value }
        }
    }

    @Test(.timeLimit(.minutes(1))) func backgroundTimeIsNotGivenBackWhileASyncDownloadIsWaitingToStart() async throws {
        try await withServer { server, address in
            let quick = (1...20).map { video("\($0)") }
            server.route("/videos", try list([video("slow")] + quick))
            server.route("/files/slow", .init(stalls: true))
            quick.forEach { server.route("/files/\($0.id)", file("aaaa")) }
            let store = LibraryStore(directory: directory)
            let sync = Task { try await store.sync(from: address) }
            var runningWhenHandedOver: Set<Int> = []
            try await eventually { store.isSyncing }

            while !quick.map(\.id).allSatisfy(store.isDownloaded) {
                if store.areDownloadsHandedOver { runningWhenHandedOver.insert(store.downloadProgress.count) }
                await Task.yield()
            }

            #expect(runningWhenHandedOver == [2])
            store.cancelTransfers(notFrom: nil)
            await #expect(throws: (any Error).self) { try await sync.value }
        }
    }

    @Test func aFileInstalledWhileSigningInIsNotFetchedAgain() async throws {
        try await withServer { server, address in
            try fixture.write(videos: [video("a")], profiles: Profile.starters)
            let access = ServerAccess { [fixture] _ in
                #expect(throws: Never.self) { try fixture.save("aaaa", for: video("a")) }
                return false
            }
            let store = LibraryStore(directory: directory, access: access)

            try await store.download("a", from: address)

            #expect(server.requestCount("/files/a") == 0)
        }
    }

    @Test func theDownloaderIsReleasedWithItsStore() async throws {
        defer { fixture.remove() }
        var store: LibraryStore? = LibraryStore(directory: directory)
        weak let downloader = store?.downloader
        #expect(downloader != nil)

        store = nil

        try await eventually { downloader == nil }
    }

    @Test func unknownProfilesAreRefused() {
        defer { fixture.remove() }
        let store = LibraryStore(directory: directory)

        #expect(!store.selectProfile("nobody"))
        #expect(!store.deleteProfile("nobody"))
        #expect(store.activeProfile.id == "kids")
    }

    @Test func profileNamesAreTrimmedCutAndNeverBlank() throws {
        defer { fixture.remove() }
        let store = LibraryStore(directory: directory)

        let added = try #require(store.addProfile(named: " Gran "))
        store.renameProfile(added.id, to: "   ")
        #expect(store.profiles.last?.name == "Gran")

        store.renameProfile(added.id, to: String(repeating: "n", count: 30))
        #expect(store.profiles.last?.name.count == Profile.longestName)

        #expect(store.addProfile(named: "  ") == nil)
        #expect(store.profiles.count == 3)
    }

    @Test func deletingTheActiveProfileActivatesAnother() throws {
        defer { fixture.remove() }
        let store = LibraryStore(directory: directory)
        let added = try #require(store.addProfile(named: "Gran"))

        #expect(store.selectProfile(added.id))
        #expect(store.deleteProfile(added.id))
        #expect(store.activeProfile.id == "kids")
    }

    @Test func theLastProfileCannotBeDeleted() {
        defer { fixture.remove() }
        let store = LibraryStore(directory: directory)

        #expect(store.deleteProfile("kids"))
        #expect(!store.deleteProfile("me"))
        #expect(LibraryStore(directory: directory).profiles.map(\.id) == ["me"])
    }

    @Test func moveSkipsUnknownIDs() throws {
        defer { fixture.remove() }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let videos = String(decoding: try JSONEncoder().encode([video("a"), video("b")]), as: UTF8.self)
        let json = #"{"activeProfileID":"p","profiles":[{"id":"p","name":"P","videoIDs":["a","lost","b"],"repeatMode":"next"}],"videos":"# + videos + "}"
        try Data(json.utf8).write(to: directory.appending(path: "library.json"))
        let store = LibraryStore(directory: directory)

        store.moveVideos(from: [1], to: 0)

        #expect(store.activeProfile.videoIDs == ["b", "lost", "a"])
    }

    @Test func unreadableFileIsLeftAloneAndReported() throws {
        defer { fixture.remove() }
        let manifest = directory.appending(path: "library.json")
        try FileManager.default.createDirectory(at: manifest, withIntermediateDirectories: true)

        let store = LibraryStore(directory: directory)
        #expect(store.hasSaveFailed)

        _ = store.addProfile(named: "New")

        #expect(store.hasSaveFailed)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).contains("library.json"))
    }

    @Test func corruptFileIsPreserved() throws {
        defer { fixture.remove() }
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
