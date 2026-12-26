import Foundation
import os

nonisolated enum SignInFailure: Error {
    case passwordNeeded
    case tooManyAttempts
    case wrongPassword
}

nonisolated struct SignedOut: Error {}

nonisolated struct ServerRoute: Equatable, Sendable {
    let address: ServerAddress
    var token: String?

    func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        guard let token else { return request }

        request.httpShouldHandleCookies = false
        request.setValue("\(ServerAccess.cookieName)=\(token)", forHTTPHeaderField: "Cookie")

        return request
    }

    func data(from url: URL?, session: URLSession) async throws -> Data {
        guard let url else { throw URLError(.badURL) }

        let (data, response) = try await session.data(for: request(for: url), delegate: TransferDelegate(origin: url))
        guard response.httpStatus == 200 else {
            Log.access.error("Request failed: status \(response.httpStatus ?? 0, privacy: .public)")
            throw response.failure
        }

        return data
    }
}

final class ServerAccess {
    nonisolated static let cookieName = "__session"

    private let needsSignIn: (ServerAddress) -> Bool
    private let passwords: PasswordStore
    private let session = URLSession(configuration: .ephemeral)
    private var routes: [ServerAddress: Task<ServerRoute, any Error>] = [:]

    init(
        passwords: PasswordStore = PasswordStore(),
        needsSignIn: @escaping (ServerAddress) -> Bool = { $0.isPublic }
    ) {
        self.needsSignIn = needsSignIn
        self.passwords = passwords
    }

    func hasPassword(for server: ServerAddress) -> Bool {
        passwords.password(for: server.host) != nil
    }

    func setPassword(_ password: String, for server: ServerAddress) -> Bool {
        routes[server] = nil

        return passwords.save(password, for: server.host)
    }

    func perform<Result: Sendable>(
        on server: ServerAddress,
        _ work: (ServerRoute) async throws -> Result
    ) async throws -> Result {
        do {
            return try await attempt(on: server, work)
        } catch is SignedOut where needsSignIn(server) {
            Log.access.notice("Signed out by \(server.host, privacy: .private(mask: .hash)), signing in again")
            return try await attempt(on: server, work)
        }
    }

    private func attempt<Result: Sendable>(
        on server: ServerAddress,
        _ work: (ServerRoute) async throws -> Result
    ) async throws -> Result {
        guard needsSignIn(server) else { return try await work(ServerRoute(address: server)) }

        let opening = routes[server] ?? Task { try await openRoute(to: server) }
        routes[server] = opening

        let route: ServerRoute

        do {
            route = try await opening.value
        } catch {
            Log.access.error(
                "No route to \(server.host, privacy: .private(mask: .hash)): \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .private)"
            )
            forget(opening, for: server)
            throw error
        }

        do {
            return try await work(route)
        } catch let error as SignedOut {
            forget(opening, for: server)
            throw error
        }
    }

    private func forget(_ opening: Task<ServerRoute, any Error>, for server: ServerAddress) {
        guard routes[server] == opening else { return }

        routes[server] = nil
    }

    private func openRoute(to server: ServerAddress) async throws -> ServerRoute {
        let token = try await signIn(to: server)
        let entrance = ServerRoute(address: server, token: token)
        let data = try await entrance.data(from: server.infoURL, session: session)

        let info = try JSONDecoder().decode(ServerInfo.self, from: data)
        guard info.app == ServerInfo.expectedApp else {
            Log.access.error("\(server.host, privacy: .private(mask: .hash)) is not a player server")
            throw URLError(.badServerResponse)
        }

        return ServerRoute(address: info.directAddress ?? server, token: token)
    }

    private func signIn(to server: ServerAddress) async throws -> String {
        guard let password = passwords.password(for: server.host) else {
            Log.access.notice("No saved password for \(server.host, privacy: .private(mask: .hash))")
            throw SignInFailure.passwordNeeded
        }
        guard let url = server.sessionURL else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpBody = try JSONEncoder().encode(["password": password])
        request.httpMethod = "POST"
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (_, response) = try await session.data(for: request, delegate: TransferDelegate(origin: url))

        switch response.httpStatus {
        case 204:
            guard let token = response.cookie(named: Self.cookieName) else {
                Log.access.error("Sign-in response carried no session")
                throw URLError(.badServerResponse)
            }

            Log.access.notice("Signed in to \(server.host, privacy: .private(mask: .hash))")
            return token
        case 401:
            Log.access.notice("Sign-in refused: status 401")
            passwords.remove(password, for: server.host)
            throw SignInFailure.wrongPassword
        case 429:
            Log.access.notice("Sign-in refused: status 429")
            throw SignInFailure.tooManyAttempts
        default:
            Log.access.error("Sign-in failed: status \(response.httpStatus ?? 0, privacy: .public)")
            throw URLError(.badServerResponse)
        }
    }
}

extension URLResponse {
    nonisolated var httpStatus: Int? { (self as? HTTPURLResponse)?.statusCode }

    nonisolated var isSignedOut: Bool { httpStatus == 401 || httpStatus == 421 }

    nonisolated var failure: any Error { isSignedOut ? SignedOut() : URLError(.badServerResponse) }

    nonisolated func cookie(named name: String) -> String? {
        guard let url,
            let header = (self as? HTTPURLResponse)?.value(forHTTPHeaderField: "Set-Cookie")
        else { return nil }

        return HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": header], for: url)
            .first { $0.name == name && !$0.value.isEmpty }?
            .value
    }
}
