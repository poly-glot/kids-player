import Vapor

struct PhoneFacingRoutes: RouteCollection {
    private struct ServerInfo: Content {
        let app: String
        let name: String
    }

    private static let maximumMessageBytes = 1_048_576

    let serverName: String
    let library: VideoLibrary
    let phones: PhoneRegistry
    let sessions: PanelSessions
    let sockets: OpenSockets

    func boot(routes: any RoutesBuilder) throws {
        let local = routes.grouped(LocalNamesOnly(sessions: sessions))

        local.get("info") { _ in ServerInfo(app: "player-server", name: serverName) }
        local.get("videos") { _ in await library.all.map(PhoneVideo.init) }
        local.get("media", ":file", use: media)
        local.grouped(SameOriginOnly())
            .boundedSocket("remote", maximumMessageBytes: Self.maximumMessageBytes, onUpgrade: connect)
    }

    @Sendable private func media(_ request: Request) async throws -> Response {
        guard let filename = request.parameters.get("file"), let file = await library.file(named: filename) else {
            throw Abort(.notFound)
        }

        let mediaType: HTTPMediaType = file.pathExtension == "jpg" ? .jpeg : .init(type: "video", subType: "mp4")

        return try await request.fileio.asyncStreamFile(at: file.path, mediaType: mediaType)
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
