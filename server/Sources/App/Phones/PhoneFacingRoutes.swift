import Vapor

struct PhoneFacingRoutes: RouteCollection {
    private struct ServerInfo: Content {
        let app: String
        let name: String
        let direct: String?
    }

    private static let maximumMessageBytes = 1_048_576

    let serverName: String
    let bucket: Bucket?
    let library: VideoLibrary
    let phones: PhoneRegistry
    let sessions: PanelSessions
    let sockets: OpenSockets

    func boot(routes: any RoutesBuilder) throws {
        let local = routes.grouped(LocalNamesOnly(sessions: sessions))

        local.get("info") { request in
            ServerInfo(app: "player-server", name: serverName, direct: Self.directHost(of: request))
        }
        local.get("videos", use: videos)
        local.get("media", ":file", use: media)
        local.grouped(SameOriginOnly())
            .boundedSocket("remote", maximumMessageBytes: Self.maximumMessageBytes, onUpgrade: connect)
    }

    private static func directHost(of request: Request) -> String? {
        guard let forwardedHost = request.headers.first(name: "X-Forwarded-Host"),
              let host = request.headers.first(name: .host),
              host != forwardedHost
        else { return nil }

        return host
    }

    @Sendable private func videos(_ request: Request) async throws -> [PhoneVideo] {
        let videos = await library.all
        guard let bucket else { return videos.map { PhoneVideo($0, url: "/\(VideoLibrary.mediaFolder)/\($0.filename)") } }

        let objects = videos.map { "\(VideoLibrary.mediaFolder)/\($0.filename)" }
        let urls = try await bucket.downloadURLs(for: objects, on: request)

        return zip(videos, urls).map { PhoneVideo($0, url: $1) }
    }

    @Sendable private func media(_ request: Request) async throws -> Response {
        guard let filename = request.parameters.get("file"), let file = await library.file(named: filename) else {
            throw Abort(.notFound)
        }

        return try await request.fileio.asyncStreamFile(at: file.path, mediaType: .init(type: "video", subType: "mp4"))
    }

    @Sendable private func connect(_ request: Request, _ socket: WebSocket) {
        let id = UUID()
        let address = request.clientAddress
        let (messages, continuation) = AsyncStream<String>.makeStream()

        sockets.add(socket, id: id)
        socket.onText { _, text in continuation.yield(text) }
        socket.onClose.whenComplete { _ in continuation.finish() }

        Task {
            let isAccepted = await phones.connect(id, address: address) { socket.send($0, promise: nil) }
            guard isAccepted else { return socket.close(code: .policyViolation, promise: nil) }

            for await text in messages {
                await phones.receive(text, from: id)
            }

            await phones.disconnect(id)
        }
    }
}
