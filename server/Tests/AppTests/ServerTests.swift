import Foundation
import NIOConcurrencyHelpers
import Testing
import VaporTesting
@testable import App

@Suite(.serialized)
struct ServerTests {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let local: HTTPHeaders = ["Host": "localhost:9330"]

    private func withServer(
        _ change: (inout Settings) -> Void = { _ in },
        _ body: (Application) async throws -> Void
    ) async throws {
        var settings = Settings(dataDirectory: folder)
        settings.serverName = "Test"
        settings.host = "127.0.0.1"
        settings.port = 0
        settings.phoneReplyTimeout = .milliseconds(300)
        settings.phonePollInterval = .milliseconds(50)
        settings.importCollectInterval = .milliseconds(50)
        change(&settings)

        let app = try await Application.make(Environment(name: "testing", arguments: ["PlayerServer"]))

        do {
            try await configure(app, settings: settings)
            try await app.startup()
            try await body(app)
        } catch {
            try await app.asyncShutdown()
            throw error
        }

        try await app.asyncShutdown()
    }

    private func call(
        _ app: Application,
        _ method: HTTPMethod,
        _ path: String,
        headers: HTTPHeaders = ["Host": "localhost"],
        body: Data? = nil
    ) async throws -> ClientResponse {
        let port = try #require(app.http.server.shared.localAddress?.port)

        return try await app.client.send(method, headers: headers, to: "http://127.0.0.1:\(port)\(path)") { request in
            guard let body else { return }

            request.body = ByteBuffer(data: body)
            if request.headers[.contentType].isEmpty { request.headers.contentType = .json }
        }
    }

    private func expect(
        _ status: HTTPStatus,
        from response: ClientResponse,
        at location: SourceLocation = #_sourceLocation
    ) {
        #expect(response.status == status, sourceLocation: location)
    }

    private func upload(_ app: Application, title: String, _ file: Data = SampleMP4.make()) async throws -> ClientResponse {
        try await call(app, .POST, "/api/videos?title=\(title)", body: file)
    }

    @Test func uploadedVideoReachesThePhoneList() async throws {
        try await withServer { app in
            let file = SampleMP4.make(seconds: 12)
            let response = try await upload(app, title: "Reef%20at%20noon", file)
            #expect(response.status == .created)
            let video = try response.content.decode(Video.self)
            #expect(video.title == "Reef at noon")
            #expect(video.duration == 12)
            #expect(video.id.hasPrefix("reef-at-noon-"))

            let listed = try await call(app, .GET, "/videos").content.decode([PhoneVideo].self)
            #expect(listed.map(\.size) == [Int64(file.count)])

            let media = try await call(app, .GET, listed[0].url)
            #expect(media.headers.contentType?.serialize() == "video/mp4")
            #expect(media.body.map { Data(buffer: $0) } == file)

            let part = try await call(app, .GET, listed[0].url, headers: ["Range": "bytes=4-7"])
            #expect(part.status == .partialContent)
            #expect(part.body.map { String(buffer: $0) } == "ftyp")
        }
    }

    @Test func renameAndDeleteSurviveRestart() async throws {
        try await withServer { app in
            let first = try await upload(app, title: "One").content.decode(Video.self)
            let second = try await upload(app, title: "Two").content.decode(Video.self)
            let renamed = try await call(app, .PATCH, "/api/videos/\(first.id)", body: Data(#"{"title":" Uno "}"#.utf8))
            #expect(renamed.status == .ok)
            try await expect(.unprocessableEntity, from: call(app, .PATCH, "/api/videos/\(first.id)", body: Data(#"{"title":" "}"#.utf8)))
            try await expect(.noContent, from: call(app, .DELETE, "/api/videos/\(second.id)"))
            try await expect(.notFound, from: call(app, .DELETE, "/api/videos/\(second.id)"))
            try await expect(.notFound, from: call(app, .GET, "/media/\(second.filename)"))
        }
        try await withServer { app in
            let videos = try await call(app, .GET, "/api/videos").content.decode([Video].self)
            #expect(videos.map(\.title) == ["Uno"])
        }
    }

    @Test func badUploadsLeaveNothingBehind() async throws {
        try await withServer { $0.maximumUploadBytes = 4096 } _: { app in
            try await expect(.unsupportedMediaType, from: upload(app, title: "Text", Data("not a video at all".utf8)))
            try await expect(.unprocessableEntity, from: upload(app, title: "Cut", SampleMP4.make().dropLast(10)))
            try await expect(.unprocessableEntity, from: upload(app, title: "Still", SampleMP4.make(seconds: 0)))
            try await expect(.payloadTooLarge, from: upload(app, title: "Big", SampleMP4.make(payload: 9000)))
            try await expect(.unprocessableEntity, from: upload(app, title: "", SampleMP4.make()))

            for name in ["uploads", "media"] {
                let left = try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(name).path)
                #expect(left.isEmpty)
            }
        }
    }

    @Test func mediaNeverLeavesItsFolder() async throws {
        try await withServer { app in
            for path in ["/media/..%2Fvideos.json", "/media/%2e%2e%2fvideos.json", "/media/videos.json"] {
                let status = try await call(app, .GET, path).status
                #expect([.forbidden, .notFound].contains(status))
            }
        }
    }

    @Test func damagedIndexStopsTheServerInsteadOfBeingReplaced() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let index = folder.appendingPathComponent("videos.json")
        try Data("broken".utf8).write(to: index)

        #expect(throws: (any Error).self) { try VideoLibrary(directory: folder) { _ in } }
        #expect(try Data(contentsOf: index) == Data("broken".utf8))
    }

    @Test func withoutPasswordOnlyThisComputerMayUseThePanel() async throws {
        try await withServer { app in
            try await expect(.ok, from: call(app, .GET, "/api/videos"))
            try await expect(.unauthorized, from: call(app, .GET, "/api/videos", headers: ["Host": "evil.example"]))
            try await expect(.unauthorized, from: call(app, .GET, "/api/videos", headers: ["Host": "192.168.1.5:9330"]))
            try await expect(.ok, from: call(app, .GET, "/info", headers: ["Host": "192.168.1.5:9330"]))
        }
    }

    @Test func otherSitesAreRefused() async throws {
        try await withServer { app in
            let foreign: HTTPHeaders = ["Host": "localhost", "Origin": "http://evil.example"]
            let own: HTTPHeaders = ["Host": "localhost", "Origin": "http://localhost"]
            try await expect(.forbidden, from: call(app, .DELETE, "/api/videos/x", headers: foreign))
            try await expect(.notFound, from: call(app, .DELETE, "/api/videos/x", headers: own))
        }
    }

    @Test func onlyTheForwardedSiteMayCallThePanel() async throws {
        try await withServer { $0.password = "secret" } _: { app in
            var headers: HTTPHeaders = ["Host": "something.run.app", "Origin": "https://x.web.app", "X-Forwarded-Host": "x.web.app"]
            try await expect(.ok, from: call(app, .GET, "/api/session", headers: headers))

            headers.replaceOrAdd(name: "X-Forwarded-Host", value: "y.web.app")
            try await expect(.forbidden, from: call(app, .GET, "/api/session", headers: headers))
        }
    }

    @Test func forwardedHostOpensNothingElse() async throws {
        try await withServer { app in
            let headers: HTTPHeaders = ["Host": "something.run.app", "X-Forwarded-Host": "localhost"]
            try await expect(.misdirectedRequest, from: call(app, .GET, "/videos", headers: headers))
            try await expect(.unauthorized, from: call(app, .GET, "/api/videos", headers: headers))
        }
    }

    @Test func eventsWithoutAnUpgradeAreRefusedAtOnce() async throws {
        try await withServer { app in
            try await expect(.upgradeRequired, from: call(app, .GET, "/api/events"))
        }
    }

    @Test func passwordSignInAndSignOut() async throws {
        try await withServer { $0.password = "correct horse" } _: { app in
            try await expect(.unauthorized, from: call(app, .GET, "/api/videos"))
            try await expect(.unauthorized, from: call(app, .POST, "/api/session", body: Data(#"{"password":"nope"}"#.utf8)))

            let signedIn = try await call(app, .POST, "/api/session", body: Data(#"{"password":"correct horse"}"#.utf8))
            let cookie = try #require(signedIn.headers.first(name: .setCookie))
            #expect(cookie.hasPrefix("__session=") && cookie.contains("HttpOnly") && cookie.contains("SameSite=Strict"))
            #expect(signedIn.headers.first(name: .cacheControl) == "private, no-cache")

            let headers: HTTPHeaders = ["Host": "localhost", "Cookie": String(cookie.prefix { $0 != ";" })]
            try await expect(.ok, from: call(app, .GET, "/api/videos", headers: headers))
            try await expect(.noContent, from: call(app, .DELETE, "/api/session", headers: headers))
            try await expect(.unauthorized, from: call(app, .GET, "/api/videos", headers: headers))
        }
    }

    @Test func signedInPanelReachesPhoneRoutesOnAnOutsideName() async throws {
        try await withServer { $0.password = "correct horse" } _: { app in
            let signedIn = try await call(app, .POST, "/api/session", body: Data(#"{"password":"correct horse"}"#.utf8))
            let cookie = try #require(signedIn.headers.first(name: .setCookie))
            let headers: HTTPHeaders = ["Host": "player.example", "Cookie": String(cookie.prefix { $0 != ";" })]

            try await expect(.ok, from: call(app, .GET, "/videos", headers: headers))
            try await expect(.misdirectedRequest, from: call(app, .GET, "/videos", headers: ["Host": "player.example"]))
        }
    }

    @Test func repeatedWrongPasswordsAreBlocked() async throws {
        try await withServer { $0.password = "right" } _: { app in
            for _ in 0..<5 {
                _ = try await call(app, .POST, "/api/session", body: Data(#"{"password":"wrong"}"#.utf8))
            }

            let response = try await call(app, .POST, "/api/session", body: Data(#"{"password":"right"}"#.utf8))
            #expect(response.status == .tooManyRequests)
        }
    }

    @Test func commandsReachThePhoneAndRepliesReturn() async throws {
        try await withServer { app in
            let phone = try await FakePhone.connect(to: app)
            let id = try await onlyPhone(app).id

            phone.reply = #""type":"ok""#
            let ok = try await command(app, id, #"{"type":"seek","position":4}"#)
            #expect(ok == CommandResult(status: .ok))
            #expect(phone.received.contains { $0.contains(#""position":4"#) })

            phone.reply = #""type":"error","reason":"not_in_profile""#
            let refusal = try await command(app, id, #"{"type":"load","videoId":"x"}"#).reason
            #expect(refusal == "not_in_profile")

            phone.reply = nil
            let silence = try await command(app, id, #"{"type":"play"}"#).reason
            #expect(silence == "no_reply")

            try await expect(.unprocessableEntity, from: call(app, .POST, "/api/phones/\(id)/commands", body: Data(#"{"type":"seek"}"#.utf8)))
            try await expect(.unprocessableEntity, from: call(app, .POST, "/api/phones/\(id)/commands", body: Data(#"{"type":"seek","position":-1}"#.utf8)))

            try await phone.close()
            try await eventually { try await phones(app).isEmpty }
            try await expect(.notFound, from: call(app, .POST, "/api/phones/\(id)/commands", body: Data(#"{"type":"play"}"#.utf8)))
        }
    }

    @Test func panelHearsAboutPhonesVideosAndFinishedDownloads() async throws {
        try await withServer { app in
            let panel = try await TestSocket.open(app, path: "/api/events")
            try await eventually { panel.texts.count == 2 }

            let phone = try await FakePhone.connect(to: app)
            try await eventually { panel.texts.contains { $0.contains(#""device":"iPhone""#) } }

            phone.reply = #""type":"downloading""#
            let id = try await onlyPhone(app).id
            let started = try await command(app, id, #"{"type":"sync"}"#).status
            #expect(started == .downloading)

            phone.finishLastCommand()
            try await eventually { panel.texts.contains { $0.contains("downloadFinished") } }

            _ = try await upload(app, title: "New")
            try await eventually { panel.texts.contains { $0.contains(#""title":"New""#) } }
            try await phone.close()
            try await panel.close()
        }
    }

    @Test func panelSocketNeedsAccess() async throws {
        try await withServer { $0.password = "secret" } _: { app in
            await #expect(throws: (any Error).self) { try await TestSocket.open(app, path: "/api/events") }
        }
    }

    @Test func onePhoneCannotAnswerForAnother() async throws {
        let registry = PhoneRegistry(replyTimeout: .milliseconds(200)) { _ in }
        let commandID = NIOLockedValueBox(0)
        let (first, second) = (UUID(), UUID())
        await registry.connect(first, address: "a") { text in
            let id = text.split(separator: ",").first { $0.contains("\"id\"") }?.filter(\.isNumber)
            commandID.withLockedValue { $0 = Int(id ?? "") ?? 0 }
        }
        await registry.connect(second, address: "b") { _ in }

        async let result = registry.run(PhoneCommand(type: .play), on: first)
        try await eventually { commandID.withLockedValue { $0 } > 0 }
        await registry.receive(#"{"type":"ok","id":\#(commandID.withLockedValue { $0 })}"#, from: second)
        #expect(try await result == .timedOut)
    }

    @Test func signingOutEndsEveryTabOfThatSession() async throws {
        try await withServer { $0.password = "secret" } _: { app in
            let signedIn = try await call(app, .POST, "/api/session", body: Data(#"{"password":"secret"}"#.utf8))
            let cookie = try #require(signedIn.headers.first(name: .setCookie)).prefix { $0 != ";" }
            let panel = try await TestSocket.open(app, path: "/api/events", cookie: String(cookie))
            #expect(!panel.isClosed)

            _ = try await call(app, .DELETE, "/api/session", headers: ["Host": "localhost", "Cookie": String(cookie)])
            try await eventually { panel.isClosed }
        }
    }

    @Test func fileOfEndlessTinyBoxesIsRefused() async throws {
        try await withServer { app in
            let boxes = Data([0, 0, 0, 8] + Array("free".utf8))
            let file = SampleMP4.make() + Data((0..<100_001).flatMap { _ in boxes })
            try await expect(.unprocessableEntity, from: upload(app, title: "Tiny", file))
        }
    }

    @Test func panelShowsThePortTheServerListensOn() async throws {
        try await withServer { app in
            let port = try #require(app.http.server.shared.localAddress?.port)
            let details = try await call(app, .GET, "/api/server", headers: local)

            #expect(String(buffer: details.body ?? ByteBuffer()).contains("\"port\":\(port)"))
        }
    }

    @Test func phoneRoutesRefuseOutsideNames() async throws {
        try await withServer { app in
            expect(.misdirectedRequest, from: try await call(app, .GET, "/videos", headers: ["Host": "attacker.example"]))
            expect(.ok, from: try await call(app, .GET, "/videos", headers: ["Host": "Studio-Mac.local:9330"]))
            expect(.ok, from: try await call(app, .GET, "/videos", headers: ["Host": "192.168.1.20:9330"]))
        }
    }

    @Test func deviceNamesAreCutToFit() async throws {
        try await withServer { app in
            let phone = try await TestSocket.open(app, path: "/remote")
            let name = String(repeating: "n", count: 500)
            phone.send(#"{"type":"hello","device":"\#(name)","state":{\#(FakePhone.state)}}"#)

            try await eventually {
                let phones = String(buffer: try await call(app, .GET, "/api/phones", headers: local).body ?? ByteBuffer())
                return phones.contains(String(repeating: "n", count: 60)) && !phones.contains(String(repeating: "n", count: 61))
            }
        }
    }

    @Test func otherSitesCannotPoseAsAPhone() async throws {
        try await withServer { app in
            await #expect(throws: (any Error).self) {
                try await TestSocket.open(app, path: "/remote", origin: "http://evil.example")
            }
        }
    }

    @Test(.timeLimit(.minutes(1))) func openSocketsDoNotHoldUpShutdown() async throws {
        let started = ContinuousClock.now
        try await withServer { app in
            _ = try await FakePhone.connect(to: app)
            _ = try await TestSocket.open(app, path: "/api/events")
        }
        #expect(ContinuousClock.now - started < .seconds(3))
    }

    private func command(_ app: Application, _ id: UUID, _ json: String) async throws -> CommandResult {
        try await call(app, .POST, "/api/phones/\(id)/commands", body: Data(json.utf8)).content.decode(CommandResult.self)
    }

    private func phones(_ app: Application) async throws -> [PhoneSummary] {
        try await call(app, .GET, "/api/phones").content.decode([PhoneSummary].self)
    }

    private func onlyPhone(_ app: Application) async throws -> PhoneSummary {
        try await eventually { try await phones(app).count == 1 }

        return try await phones(app)[0]
    }

    @Test func youtubeImportRefusesAnythingButAVideo() async throws {
        try await withServer { app in
            for source in ["", "https://example.com/watch?v=dQw4w9WgXcQ", "https://www.youtube.com/@channel"] {
                let body = try JSONEncoder().encode(["source": source])
                try await expect(.unprocessableEntity, from: call(app, .POST, "/api/videos/youtube", body: body))
            }
        }
    }

    @Test func thumbnailIsServedAndDeletedWithItsVideo() async throws {
        let library = try VideoLibrary(directory: folder) { _ in }
        let uploads = folder.appendingPathComponent("uploads")
        let file = uploads.appendingPathComponent("clip.mp4")
        let picture = uploads.appendingPathComponent("clip.jpg")
        try SampleMP4.make().write(to: file)
        try Data("jpeg".utf8).write(to: picture)

        let video = try await library.add(file, thumbnail: picture, title: "Clip", duration: 3, size: 64)
        let thumbnail = try #require(video.thumbnail)
        #expect(await library.file(named: thumbnail) != nil)

        try await library.delete(video.id)
        #expect(await library.file(named: thumbnail) == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("media").path).isEmpty)
    }

    @Test func finishedImportsAreCollectedIntoTheLibrary() async throws {
        let imports = folder.appendingPathComponent("imports")
        let good = imports.appendingPathComponent("good")
        let bad = imports.appendingPathComponent("bad")
        try FileManager.default.createDirectory(at: good, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try SampleMP4.make().write(to: good.appendingPathComponent("video.mp4"))
        try Data("jpeg".utf8).write(to: good.appendingPathComponent("video.jpg"))
        try Data(#"{"title":"Clip"}"#.utf8).write(to: good.appendingPathComponent("outcome.json"))
        try Data(#"{"reason":"Unavailable"}"#.utf8).write(to: bad.appendingPathComponent("outcome.json"))

        try await withServer { app in
            try await Task.sleep(for: .milliseconds(400))

            let listed = try await call(app, .GET, "/api/videos", headers: local)
            let text = String(buffer: listed.body ?? ByteBuffer())
            #expect(text.contains(#""title":"Clip""#) && text.contains(#""thumbnail":"clip-"#))
            #expect(try FileManager.default.contentsOfDirectory(atPath: imports.path).isEmpty)
        }
    }
}

struct YouTubeIDTests {
    @Test(arguments: [
        "dQw4w9WgXcQ",
        "  dQw4w9WgXcQ\n",
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
        "http://youtube.com/watch?feature=share&v=dQw4w9WgXcQ&t=42s",
        "https://m.youtube.com/watch?v=dQw4w9WgXcQ&list=PL123&index=2",
        "https://music.youtube.com/watch?v=dQw4w9WgXcQ&si=abc",
        "https://www.youtubekids.com/watch?v=dQw4w9WgXcQ",
        "https://youtu.be/dQw4w9WgXcQ",
        "https://youtu.be/dQw4w9WgXcQ?si=AbCdEf123&t=10",
        "youtu.be/dQw4w9WgXcQ",
        "www.youtube.com/watch?v=dQw4w9WgXcQ",
        "//www.youtube.com/embed/dQw4w9WgXcQ",
        "https://www.youtube.com/embed/dQw4w9WgXcQ?autoplay=1&start=5",
        "https://www.youtube-nocookie.com/embed/dQw4w9WgXcQ",
        "https://www.youtube.com/shorts/dQw4w9WgXcQ?feature=share",
        "https://www.youtube.com/live/dQw4w9WgXcQ",
        "https://www.youtube.com/v/dQw4w9WgXcQ",
        "https://www.youtube.com/watch/dQw4w9WgXcQ",
        "https://www.youtube.com/attribution_link?a=x&u=%2Fwatch%3Fv%3DdQw4w9WgXcQ%26feature%3Dshare",
        #"<iframe width="560" height="315" src="https://www.youtube.com/embed/dQw4w9WgXcQ?si=abc" allowfullscreen></iframe>"#,
    ])
    func everyKindOfLinkGivesTheID(source: String) {
        #expect(YouTubeID(source)?.value == "dQw4w9WgXcQ")
    }

    @Test(arguments: [
        "",
        "short",
        "dQw4w9WgXcQ-too-long",
        "https://vimeo.com/dQw4w9WgXcQ",
        "https://notyoutube.com/watch?v=dQw4w9WgXcQ",
        "https://youtube.com.evil.example/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com/watch?v=bad",
        "https://www.youtube.com/playlist?list=PL1234567890",
        "https://www.youtube.com/@somechannel",
        "https://www.youtube.com/embed/",
    ])
    func everythingElseIsRefused(source: String) {
        #expect(YouTubeID(source) == nil)
    }
}
