import Vapor

struct PanelRoutes: RouteCollection {
    private struct SessionStatus: Content {
        let isSignedIn: Bool
        let usesPassword: Bool
    }

    private struct SignIn: Content {
        let password: String
    }

    private struct ServerDetails: Content {
        let name: String
        let port: Int
        let addresses: [String]
    }

    private struct TitleChange: Content {
        let title: String
    }

    private struct YouTubeSource: Content {
        let source: String
    }

    let settings: Settings
    let sessions: PanelSessions
    let library: VideoLibrary
    let imports: YouTubeImport
    let phones: PhoneRegistry
    let panels: PanelHub
    let sockets: OpenSockets

    private static let maximumMessageBytes = 1024

    private let limiter = SignInLimiter()

    private var access: PanelAccess { PanelAccess(password: settings.password, sessions: sessions) }

    func boot(routes: any RoutesBuilder) throws {
        let api = routes.grouped("api").grouped(SameOriginOnly())

        api.get("session", use: sessionStatus)
        api.post("session", use: signIn)
        api.delete("session", use: signOut)

        let panel = api.grouped(access)
        panel.get("server", use: serverDetails)
        panel.get("videos") { _ in await library.all }
        panel.on(.POST, "videos", body: .stream, use: upload)
        panel.post("videos", "youtube", use: importFromYouTube)
        panel.patch("videos", ":id", use: rename)
        panel.delete("videos", ":id", use: delete)
        panel.get("phones", use: currentPhones)
        panel.post("phones", ":id", "commands", use: runCommand)
        panel.boundedSocket("events", maximumMessageBytes: Self.maximumMessageBytes, onUpgrade: watch)
    }

    @Sendable private func sessionStatus(_ request: Request) async -> SessionStatus {
        SessionStatus(isSignedIn: access.isAllowed(request), usesPassword: settings.password != nil)
    }

    @Sendable private func signIn(_ request: Request) async throws -> Response {
        let response = Response(status: .noContent)
        guard let password = settings.password else { return response }

        let attempt = try request.content.decode(SignIn.self).password
        try await limiter.check(attempt, against: password, from: request.clientAddress)
        response.cookies = sessions.start()

        return response
    }

    @Sendable private func signOut(_ request: Request) async -> Response {
        let response = Response(status: .noContent)
        guard let token = sessions.token(in: request) else { return response }

        response.cookies = sessions.end(token)
        sockets.close(ownedBy: token)

        return response
    }

    @Sendable private func serverDetails(_ request: Request) async -> ServerDetails {
        let port = request.application.http.server.shared.localAddress?.port ?? settings.port

        return ServerDetails(name: settings.serverName, port: port, addresses: LocalAddresses.current())
    }

    @Sendable private func upload(_ request: Request) async throws -> Response {
        let title = try Video.validTitle(request.query["title"])
        let video = try await VideoUpload(library: library, maximumBytes: settings.maximumUploadBytes)
            .receive(request, title: title)

        return try await video.encodeResponse(status: .created, for: request)
    }

    @Sendable private func importFromYouTube(_ request: Request) async throws -> HTTPStatus {
        guard let id = YouTubeID(try request.content.decode(YouTubeSource.self).source) else {
            throw Abort(.unprocessableEntity, reason: "That is not a YouTube link or video ID.")
        }

        if let job = settings.importJob {
            try await ImportJob(name: job).start(id, with: request.client)
        } else {
            Task { [imports] in await imports.download(id) }
        }

        return .accepted
    }

    @Sendable private func rename(_ request: Request) async throws -> Video {
        let title = try Video.validTitle(request.content.decode(TitleChange.self).title)

        return try await library.rename(request.parameters.require("id"), to: title)
    }

    @Sendable private func delete(_ request: Request) async throws -> HTTPStatus {
        try await library.delete(request.parameters.require("id"))

        return .noContent
    }

    @Sendable private func currentPhones(_ request: Request) async -> [PhoneSummary] {
        await phones.requestStates()

        return await phones.summaries
    }

    @Sendable private func runCommand(_ request: Request) async throws -> CommandResult {
        let phoneID = try request.parameters.require("id", as: UUID.self)
        let command = try request.content.decode(PhoneCommand.self).validated()
        let result = try await phones.run(command, on: phoneID)
        await phones.requestStates()

        return result
    }

    @Sendable private func watch(_ request: Request, _ socket: WebSocket) {
        let id = UUID()
        sockets.add(socket, id: id, owner: sessions.token(in: request))
        guard access.isAllowed(request) else { return socket.close(code: .policyViolation, promise: nil) }

        Task {
            panels.join(id, socket: socket)

            try? await socket.onClose.get()
            panels.leave(id)
        }
    }
}

enum LocalAddresses {
    static func current() -> [String] {
        let devices = (try? System.enumerateDevices()) ?? []
        let addresses = devices.compactMap(\.address)
            .filter { $0.protocol == .inet }
            .compactMap(\.ipAddress)
            .filter { !$0.hasPrefix("127.") && !$0.hasPrefix("169.254.") }

        return Array(Set(addresses)).sorted()
    }
}
