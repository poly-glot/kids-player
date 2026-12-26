import Vapor

struct PanelAccess: AsyncMiddleware {
    let password: String?
    let sessions: PanelSessions

    func isAllowed(_ request: Request) -> Bool {
        password == nil ? isFromThisComputer(request) : sessions.token(in: request) != nil
    }

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard isAllowed(request) else {
            throw Abort(.unauthorized, reason: "Sign in to use the control panel.")
        }

        return try await next.respond(to: request)
    }

    private func isFromThisComputer(_ request: Request) -> Bool {
        let address = request.remoteAddress?.ipAddress ?? ""
        let isLoopback = address.hasPrefix("127.") || address == "::1" || address.hasPrefix("::ffff:127.")

        return isLoopback && ["localhost", "127.0.0.1", "[::1]"].contains(request.hostname)
    }
}
