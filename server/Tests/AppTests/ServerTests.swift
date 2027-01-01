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
        let started = try await call(app, .POST, "/api/uploads", body: Data(#"{"size":\#(file.count)}"#.utf8))
        guard started.status == .ok else { return started }

        let ticket = try started.content.decode(VideoUpload.Ticket.self)
        let sent = try await call(app, .PUT, ticket.url, body: file)
        guard sent.status == .noContent else { return sent }

        return try await call(app, .POST, "/api/videos", body: Data(#"{"title":"\#(title)","upload":"\#(ticket.id)"}"#.utf8))
    }

    @Test func uploadedVideoReachesThePhoneList() async throws {
        try await withServer { app in
            let file = SampleMP4.make(seconds: 12)
            let response = try await upload(app, title: "Reef at noon", file)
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

            let preview = try await call(app, .GET, "/api/videos/\(video.id)/preview")
            #expect(preview.body.map { Data(buffer: $0) } == file)
            try await expect(.notFound, from: call(app, .GET, "/api/videos/missing/preview"))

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
            try await expect(.payloadTooLarge, from: call(app, .PUT, "/api/uploads/\(UUID())", body: SampleMP4.make(payload: 9000)))
            try await expect(.notFound, from: call(app, .POST, "/api/videos", body: Data(#"{"title":"Lost","upload":"\#(UUID())"}"#.utf8)))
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

        await #expect(throws: (any Error).self) { try await VideoLibrary(directory: folder, bucket: nil) { _ in } }
        #expect(try Data(contentsOf: index) == Data("broken".utf8))
    }

    @Test func bucketListIsEmptyOnlyWhenTheBucketHasNone() async throws {
        let fresh = try await VideoLibrary(directory: folder, bucket: FakeGoogle().bucket()) { _ in }
        #expect(await fresh.all.isEmpty)

        for refusal in [HTTPStatus.unauthorized, .forbidden, .serviceUnavailable] {
            await #expect(throws: Abort.self) {
                try await VideoLibrary(directory: folder, bucket: FakeGoogle(refusal: refusal).bucket()) { _ in }
            }
        }
    }

    @Test func bucketKeepsVideosAndTheirList() async throws {
        let (first, second, text) = (UUID(), UUID(), UUID())
        let long = SampleMP4.make(seconds: 7, payload: 17 * 1024 * 1024)
        let google = FakeGoogle(objects: [
            "media/gone.mp4": Data("gone".utf8),
            "uploads/\(first.uuidString)": long,
            "uploads/\(second.uuidString)": SampleMP4.make(),
            "uploads/\(text.uuidString)": Data("not a video at all".utf8),
            "videos.json": Data(#"[{"duration":1,"id":"old","size":3,"title":"Old"},{"duration":1,"id":"gone","size":4,"title":"Gone"}]"#.utf8),
        ])

        try await withServer { app in
            let library = try await VideoLibrary(directory: folder, bucket: google.bucket()) { _ in }
            let request = Request(application: app, on: app.eventLoopGroup.any())
            let uploads = VideoUpload(library: library, maximumBytes: Int64(long.count), bucket: google.bucket())
            let strict = VideoUpload(library: library, maximumBytes: 10, bucket: google.bucket())

            await #expect(throws: Abort.self) { try await strict.finish(first, title: "Big", on: request) }
            await #expect(throws: Abort.self) { try await uploads.finish(text, title: "Text", on: request) }
            await #expect(throws: Abort.self) { try await uploads.finish(UUID(), title: "Lost", on: request) }

            async let reef = uploads.finish(first, title: "Reef", on: request)
            async let dune = uploads.finish(second, title: "Dune", on: request)
            async let renamed = library.rename("old", to: "Older")
            async let deleted: Void = library.delete("gone")
            _ = try await (dune, renamed, deleted)

            let added = try await reef
            #expect(added.duration == 7)
            #expect(google.objects[VideoLibrary.mediaObject(for: added)] == long)
            #expect(google.objects["uploads/\(first.uuidString)"] == nil)
            #expect(google.objects["media/gone.mp4"] == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("checks").path).isEmpty)

            let stored = try await VideoLibrary(directory: folder, bucket: google.bucket()) { _ in }
            #expect(await Set(stored.all.map(\.title)) == ["Dune", "Older", "Reef"])
        }
    }

    @Test func clusterTokenIsExchangedAndKeptUntilItRunsOut() async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("token")
        let federation = GoogleFederation(audience: "//iam.example/pool", signerEmail: "signer@example.com", tokenFile: file.path)
        let (lasting, brief) = (FakeGoogle(), FakeGoogle(tokenLifetime: 60))
        let cached = lasting.bucket(federation: federation).identity
        let expiring = brief.bucket(federation: federation).identity

        for subject in ["first", "second"] {
            try Data("\(subject)\n".utf8).write(to: file)
            #expect(try await cached.token() == "fake-token")
            #expect(try await expiring.token() == "fake-token")
        }

        let sent = try brief.tokenRequests.map { try $0.content.decode([String: String].self) }
        #expect(lasting.tokenRequests.count == 1)
        #expect(sent.map { $0["subject_token"] } == ["first", "second"])
        #expect(brief.tokenRequests[0].url.string == "https://sts.googleapis.com/v1/token")
        #expect(sent[0] == [
            "audience": "//iam.example/pool",
            "grant_type": "urn:ietf:params:oauth:grant-type:token-exchange",
            "requested_token_type": "urn:ietf:params:oauth:token-type:access_token",
            "scope": "https://www.googleapis.com/auth/cloud-platform",
            "subject_token": "first",
            "subject_token_type": "urn:ietf:params:oauth:token-type:jwt",
        ])
        #expect(try await cached.email() == "signer@example.com")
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

    @Test func infoNamesTheDirectHostOnlyBehindAForwarder() async throws {
        try await withServer { app in
            func info(_ headers: HTTPHeaders) async throws -> String {
                String(buffer: try await call(app, .GET, "/info", headers: headers).body ?? ByteBuffer())
            }

            let forwarded = try await info(["Host": "localhost:9330", "X-Forwarded-Host": "player.example"])
            #expect(forwarded.contains(#""direct":"localhost:9330""#))

            let same = try await info(["Host": "localhost", "X-Forwarded-Host": "localhost"])
            #expect(!same.contains("direct"))

            let plain = try await info(["Host": "localhost"])
            #expect(!plain.contains("direct"))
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
}
