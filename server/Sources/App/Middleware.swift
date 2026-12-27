import Vapor

extension Request {
    var hostname: String {
        let host = headers.first(name: .host) ?? ""
        guard let colon = host.lastIndex(of: ":"), !host.hasSuffix("]") else { return host }

        return String(host[..<colon])
    }

    var clientAddress: String {
        remoteAddress?.ipAddress ?? "unknown"
    }
}

struct LocalNamesOnly: AsyncMiddleware {
    let sessions: PanelSessions

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard Self.isLocal(request.hostname.lowercased()) || sessions.token(in: request) != nil else {
            throw Abort(.misdirectedRequest, reason: "Use the server's IP address or its .local name.")
        }

        return try await next.respond(to: request)
    }

    static func isLocal(_ hostname: String) -> Bool {
        let isIPv4 = !hostname.isEmpty && hostname.allSatisfy { $0.isNumber || $0 == "." }
        let isIPv6 = hostname.hasPrefix("[")

        return isIPv4 || isIPv6 || hostname == "localhost" || hostname.hasSuffix(".local")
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
        if let publicHost = request.headers.first(name: "X-Forwarded-Host"), origin == "https://\(publicHost)" { return true }
        guard let host = request.headers.first(name: .host) else { return false }

        return origin == "http://\(host)" || origin == "https://\(host)"
    }
}

struct SecurityHeaders: AsyncMiddleware {
    private static let policy = [
        "default-src 'self'", "base-uri 'none'", "connect-src 'self' https://storage.googleapis.com", "form-action 'self'", "frame-ancestors 'none'",
        "media-src 'self' https://storage.googleapis.com", "object-src 'none'",
    ].joined(separator: "; ")

    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response = try await next.respond(to: request)
        response.headers.replaceOrAdd(name: "Content-Security-Policy", value: Self.policy)
        response.headers.replaceOrAdd(name: "Referrer-Policy", value: "no-referrer")
        response.headers.replaceOrAdd(name: "X-Content-Type-Options", value: "nosniff")

        if response.headers[.cacheControl].isEmpty {
            response.headers.add(name: .cacheControl, value: "private, no-cache")
        }

        return response
    }
}
