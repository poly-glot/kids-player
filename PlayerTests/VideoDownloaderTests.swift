import Foundation
import Testing

@testable import Player

struct VideoDownloaderTests {
    private final class Site {
        let server: StubServer
        let address: ServerAddress
        private(set) var installed: [String: String] = [:]
        private(set) lazy var downloader = VideoDownloader(configuration: configuration, stallLimit: stallLimit) { [unowned self] file, video in
            installed[video.id] = try String(contentsOf: file, encoding: .utf8)
        }
        private let configuration: URLSessionConfiguration
        private let stallLimit: Duration

        init(_ configuration: URLSessionConfiguration, stallLimit: Duration) async throws {
            self.configuration = configuration
            self.stallLimit = stallLimit
            server = try StubServer()
            address = try await server.start()
        }

        func transfer(_ id: String = "a", from server: ServerAddress? = nil) -> VideoTransfer {
            let video = Video(id: id, title: id, duration: 9, size: 4, url: "/files/\(id)")

            return VideoTransfer(server: server ?? address, video: video)
        }

        func request(_ id: String = "a") throws -> URLRequest {
            try VideoServer(route: ServerRoute(address: address), session: downloader.session).request(for: transfer(id).video)
        }

        func download(_ id: String = "a", onProgress: @escaping (Double) -> Void = { _ in }) async throws {
            try await downloader.download(transfer(id), with: request(id), onProgress: onProgress)
        }

        func startUnattended(_ transfer: VideoTransfer) throws -> URLSessionDownloadTask {
            let task = downloader.session.downloadTask(with: try request(transfer.video.id))
            try transfer.describe(task)
            task.resume()

            return task
        }
    }

    private func withSite(
        _ configuration: URLSessionConfiguration = .ephemeral,
        stallLimit: Duration = .seconds(60),
        _ body: (Site) async throws -> Void
    ) async throws {
        let site = try await Site(configuration, stallLimit: stallLimit)
        defer {
            site.downloader.session.invalidateAndCancel()
            site.server.stop()
        }

        try await body(site)
    }

    @Test func aCompleteFileIsInstalledAndReported() async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(body: Data("aaaa".utf8)))
            var progress: [Double] = []

            try await site.download { progress.append($0) }

            #expect(site.installed == ["a": "aaaa"])
            #expect(progress.last == 1)
            #expect(site.downloader.waiterCount == 0)
        }
    }

    @Test(arguments: [("200 OK", "aaa"), ("404 Not Found", "aaaa"), ("206 Partial Content", "aaaa")])
    func anythingButTheWholeFileIsRefused(status: String, body: String) async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(status: status, body: Data(body.utf8)))

            await #expect(throws: URLError(.badServerResponse)) { try await site.download() }

            #expect(site.installed.isEmpty)
        }
    }

    @Test func aDownloadTheSystemResumedIsAccepted() async throws {
        try await withSite { site in
            let resumed = "Content-Range: bytes 2-3/4\r\n"
            site.server.route("/files/a", .init(status: "206 Partial Content", headers: resumed, body: Data("aaaa".utf8)))

            try await site.download()

            #expect(site.installed == ["a": "aaaa"])
        }
    }

    @Test(arguments: ["401 Unauthorized", "421 Misdirected Request"])
    func anEndedSessionIsReportedAsSignedOut(status: String) async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(status: status, body: Data("aaaa".utf8)))

            await #expect(throws: SignedOut.self) { try await site.download() }

            #expect(site.installed.isEmpty)
        }
    }

    @Test func anEphemeralSessionNeverAsksTheServerARedirectPointsTo() async throws {
        try await withSite { site in
            let other = "Location: http://localhost:\(site.address.port)/files/b\r\n"
            site.server.route("/files/a", .init(status: "302 Found", headers: other))
            site.server.route("/files/b", .init(body: Data("bbbb".utf8)))

            await #expect(throws: URLError(.badServerResponse)) { try await site.download() }

            #expect(site.server.requestCount("/files/b") == 0)
            #expect(site.installed.isEmpty)
        }
    }

    @Test(.timeLimit(.minutes(1))) func aBackgroundSessionFollowsARedirectToAnotherServerButRefusesTheFile() async throws {
        try await withSite(.videoDownloads(identifier: UUID().uuidString)) { site in
            let other = "Location: http://localhost:\(site.address.port)/files/b\r\n"
            site.server.route("/files/a", .init(status: "302 Found", headers: other))
            site.server.route("/files/b", .init(body: Data("bbbb".utf8)))

            await #expect(throws: URLError(.badServerResponse)) { try await site.download() }

            #expect(site.server.requestCount("/files/b") > 0)
            #expect(site.installed.isEmpty)
        }
    }

    @Test(.timeLimit(.minutes(1))) func aBackgroundDownloadFailsWhenTheServerGoesAway() async throws {
        try await withSite(.videoDownloads(identifier: UUID().uuidString), stallLimit: .milliseconds(600)) { site in
            site.server.route("/files/a", .init(stalls: true))
            let download = Task { try await site.download() }
            try await eventually { site.server.requestCount("/files/a") == 1 }

            site.server.stop()

            await #expect(throws: URLError(.timedOut)) { try await download.value }
            #expect(site.downloader.waiterCount == 0)
        }
    }

    @Test(.timeLimit(.minutes(1))) func aStalledTransferNobodyWaitsForIsLeftRunning() async throws {
        try await withSite(stallLimit: .milliseconds(60)) { site in
            site.server.route("/files/a", .init(stalls: true))
            site.server.route("/files/b", .init(stalls: true))
            let unattended = try site.startUnattended(site.transfer("a"))
            await #expect(throws: URLError(.timedOut)) { try await site.download("b") }

            #expect(unattended.state == .running)
        }
    }

    @Test func aTransferIsStalledOnceNothingArrivesForTheWholeLimit() {
        var watch = StallWatch(limit: .seconds(60))

        let checks = (1...6).map { _ in watch.isStalled(received: 0, after: .seconds(10)) }

        #expect(checks == [false, false, false, false, false, true])
    }

    @Test(arguments: [(Int64(1), Duration.seconds(10)), (0, .seconds(3600))])
    func newBytesAndSuspendedTimeStartTheLimitAgain(received: Int64, elapsed: Duration) {
        var watch = StallWatch(limit: .seconds(60))
        for _ in 1...5 { _ = watch.isStalled(received: 0, after: .seconds(10)) }

        let checks = [elapsed, .seconds(10)].map { watch.isStalled(received: received, after: $0) }

        #expect(checks == [false, false])
    }

    @Test func aRedirectWithinTheServerIsFollowed() async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(status: "302 Found", headers: "Location: /files/b\r\n"))
            site.server.route("/files/b", .init(body: Data("bbbb".utf8)))

            try await site.download()

            #expect(site.installed == ["a": "bbbb"])
        }
    }

    @Test(.timeLimit(.minutes(1))) func moreBytesThanPromisedStopTheTransfer() async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(body: Data(count: 1_000_000), stalls: true))

            await #expect(throws: URLError(.dataLengthExceedsMaximum)) { try await site.download() }

            #expect(site.installed.isEmpty)
        }
    }

    @Test(.timeLimit(.minutes(1))) func cancellingStopsTheTransfer() async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(stalls: true))
            let download = Task { try await site.download() }
            try await eventually { site.server.requestCount("/files/a") == 1 }

            download.cancel()

            await #expect(throws: URLError.self) { try await download.value }
            #expect(site.downloader.waiterCount == 0)
        }
    }

    @Test func aFileThatFinishesWithNobodyWaitingIsStillInstalled() async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(body: Data("aaaa".utf8)))

            _ = try site.startUnattended(site.transfer())

            try await eventually { site.installed == ["a": "aaaa"] }
        }
    }

    @Test(.timeLimit(.minutes(1))) func aTransferLeftRunningIsJoinedInsteadOfRestarted() async throws {
        try await withSite { site in
            site.server.route("/files/a", .init(stalls: true))
            let task = try site.startUnattended(site.transfer())

            let download = Task { try await site.download() }
            try await eventually { site.downloader.waiterCount == 1 && site.server.requestCount("/files/a") == 1 }
            task.cancel()

            await #expect(throws: URLError.self) { try await download.value }
            #expect(site.server.requestCount("/files/a") == 1)
        }
    }

    @Test(.timeLimit(.minutes(1))) func aTransferLeftRunningFromAnotherServerIsReplaced() async throws {
        try await withSite { site in
            let other = try #require(ServerAddress(host: "192.0.2.1", port: 9330))
            site.server.route("/files/a", .init(stalls: true), .init(body: Data("aaaa".utf8)))
            let outdated = try site.startUnattended(site.transfer(from: other))
            try await eventually { site.server.requestCount("/files/a") == 1 }

            try await site.download()

            #expect(site.installed == ["a": "aaaa"])
            try await eventually { outdated.state == .completed }
        }
    }

    @Test(.timeLimit(.minutes(1))) func changingServerStopsOnlyTransfersLeftFromOthers() async throws {
        try await withSite { site in
            let other = try #require(ServerAddress(host: "192.0.2.1", port: 9330))
            site.server.route("/files/a", .init(stalls: true))
            site.server.route("/files/b", .init(stalls: true))
            let kept = try site.startUnattended(site.transfer("a"))
            let outdated = try site.startUnattended(site.transfer("b", from: other))

            await site.downloader.cancelUnattended(notFrom: site.address)

            try await eventually { outdated.state == .completed }
            #expect(kept.state == .running)
        }
    }

    @Test func deliveredBackgroundEventsAreTakenOnce() async throws {
        try await withSite { site in
            let downloader = site.downloader
            #expect(!downloader.takeEventsDelivered())

            downloader.urlSessionDidFinishEvents(forBackgroundURLSession: downloader.session)

            #expect(downloader.takeEventsDelivered())
            #expect(!downloader.takeEventsDelivered())
        }
    }
}
