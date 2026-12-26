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

        return isLoopback && ["localhost", "127.0.0.1", "[::1]"].contains(hostname(of: request))
    }

    private func hostname(of request: Request) -> String {
        let host = request.headers.first(name: .host) ?? ""
        guard let colon = host.lastIndex(of: ":"), !host.hasSuffix("]") else { return host }

        return String(host[..<colon])
    }
}

struct SameOriginOnly: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        if let origin = request.headers.first(name: .origin), !matches(origin, request) {
            throw Abort(.forbidden, reason: "Requests from other sites are not allowed.")
        }

        return try await next.respond(to: request)
    }

    private func matches(_ origin: String, _ request: Request) -> Bool {
        guard let host = request.headers.first(name: .host) else { return false }

        return origin == "http://\(host)" || origin == "https://\(host)"
    }
}

struct SecurityHeaders: AsyncMiddleware {
    private static let policy = [
        "default-src 'self'", "base-uri 'none'", "form-action 'self'", "frame-ancestors 'none'", "object-src 'none'",
    ].joined(separator: "; ")

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response = try await next.respond(to: request)
        response.headers.replaceOrAdd(name: "Content-Security-Policy", value: Self.policy)
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")

        if response.headers[.cacheControl].isEmpty {
            response.headers.add(name: .cacheControl, value: "no-cache")
        }

        return response
    }
}
