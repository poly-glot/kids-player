import Foundation
import Testing

@testable import Player

@Suite(.serialized)
struct ServerAccessTests {
    private struct Site {
        let access: ServerAccess
        let address: ServerAddress
        let passwords: PasswordStore
        let server: StubServer
    }

    private let fixture = LibraryFixture()

    private func signedIn(_ token: String) -> StubServer.Response {
        .init(status: "204 No Content", headers: "Set-Cookie: __session=\(token); Max-Age=60; Path=/; HttpOnly; SameSite=Strict\r\n")
    }

    private func info(direct: String? = nil) throws -> StubServer.Response {
        .init(body: try JSONEncoder().encode(ServerInfo(app: "player-server", name: "Den", direct: direct)))
    }

    private func withSite(password: String? = "secret", _ body: (Site) async throws -> Void) async throws {
        let server = try StubServer()
        let address = try await server.start()
        let passwords = PasswordStore(service: UUID().uuidString)
        let access = ServerAccess(passwords: passwords) { _ in true }
        defer {
            server.stop()
            passwords.password(for: address.host).map { passwords.remove($0, for: address.host) }
            fixture.remove()
        }

        if let password { #expect(access.setPassword(password, for: address)) }
        server.route("/info", try info())

        try await body(Site(access: access, address: address, passwords: passwords, server: server))
    }

    @Test func passwordsAreKeptPerHost() {
        let passwords = PasswordStore(service: UUID().uuidString)
        #expect(passwords.save("one", for: "a.example"))
        #expect(passwords.save("two", for: "a.example"))
        #expect(passwords.password(for: "a.example") == "two")
        #expect(passwords.password(for: "b.example") == nil)

        passwords.remove("one", for: "a.example")
        #expect(passwords.password(for: "a.example") == "two")

        passwords.remove("two", for: "a.example")
        #expect(passwords.password(for: "a.example") == nil)
    }

    @Test func secureSessionCookieIsReadOverHTTPS() throws {
        let headers = ["Set-Cookie": "__session=a+b/c=; Max-Age=60; Path=/; Secure; HttpOnly; SameSite=Strict"]
        let url = try #require(URL(string: "https://player.example/api/session"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 204, httpVersion: nil, headerFields: headers))

        #expect(response.cookie(named: "__session") == "a+b/c=")
        #expect(response.cookie(named: "other") == nil)
    }

    @Test func syncSendsTheSessionWithEveryRequest() async throws {
        try await withSite { site in
            let video = Video(id: "a", title: "a", duration: 9, size: 4, url: "/files/a")
            site.server.route("/api/session", signedIn("a+b/c="))
            site.server.route("/videos", .init(body: try JSONEncoder().encode([video])))
            site.server.route("/files/a", .init(body: Data("aaaa".utf8)))
            let store = LibraryStore(directory: fixture.directory, access: site.access)

            try await store.sync(from: site.address)

            #expect(store.isDownloaded("a"))
            #expect(site.server.requestCount("/api/session") == 1)
            #expect(site.server.cookies("/api/session") == [nil])

            for path in ["/info", "/videos", "/files/a"] {
                #expect(site.server.cookies(path) == ["__session=a+b/c="])
            }
        }
    }

    @Test(arguments: ["401 Unauthorized", "421 Misdirected Request"])
    func anEndedSessionIsRenewedOnce(status: String) async throws {
        try await withSite { site in
            site.server.route("/api/session", signedIn("old"), signedIn("new"))
            site.server.route("/videos", .init(status: status), .init(body: Data("[]".utf8)))
            let store = LibraryStore(directory: fixture.directory, access: site.access)

            try await store.sync(from: site.address)

            #expect(site.server.cookies("/videos") == ["__session=old", "__session=new"])
        }
    }

    @Test func aServerThatKeepsRefusingIsNotAskedForever() async throws {
        try await withSite { site in
            site.server.route("/api/session", signedIn("t"))
            site.server.route("/videos", .init(status: "421 Misdirected Request"))
            let store = LibraryStore(directory: fixture.directory, access: site.access)

            await #expect(throws: SignedOut.self) { try await store.sync(from: site.address) }

            #expect(site.server.requestCount("/videos") == 2)
            #expect(site.server.requestCount("/api/session") == 2)
        }
    }

    @Test func simultaneousRequestsShareOneSignIn() async throws {
        try await withSite { site in
            site.server.route("/api/session", signedIn("t"))

            async let first = site.access.perform(on: site.address) { $0.token }
            async let second = site.access.perform(on: site.address) { $0.token }

            let tokens = try await [first, second]

            #expect(tokens == ["t", "t"])
            #expect(site.server.requestCount("/api/session") == 1)
        }
    }

    @Test func theDirectHostTakesOverAfterSignIn() async throws {
        try await withSite { site in
            site.server.route("/api/session", signedIn("t"))
            site.server.route("/info", try info(direct: "player-1.a.run.app"))

            let direct = try #require(ServerAddress(host: "player-1.a.run.app", port: 443))
            let route = try await site.access.perform(on: site.address) { $0 }

            #expect(route == ServerRoute(address: direct, token: "t"))
        }
    }

    @Test func aWrongPasswordIsForgottenAndNotSentAgain() async throws {
        try await withSite { site in
            site.server.route("/api/session", .init(status: "401 Unauthorized"))

            await #expect(throws: SignInFailure.wrongPassword) { try await site.access.perform(on: site.address) { _ in } }
            await #expect(throws: SignInFailure.passwordNeeded) { try await site.access.perform(on: site.address) { _ in } }

            #expect(site.server.requestCount("/api/session") == 1)
        }
    }

    @Test func tooManyAttemptsKeepsThePassword() async throws {
        try await withSite { site in
            site.server.route("/api/session", .init(status: "429 Too Many Requests"))

            await #expect(throws: SignInFailure.tooManyAttempts) { try await site.access.perform(on: site.address) { _ in } }

            #expect(site.access.hasPassword(for: site.address))
        }
    }

    @Test func localServersAreNeverSignedInTo() async throws {
        let server = try StubServer()
        let address = try await server.start()
        defer { server.stop() }

        let route = try await ServerAccess().perform(on: address) { $0 }

        #expect(route == ServerRoute(address: address))
        #expect(server.requestCount("/api/session") == 0)
    }

    private func makeConnection(_ access: ServerAccess) throws -> RemoteConnection {
        let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))

        return RemoteConnection(defaults: defaults, access: access, timing: RemoteTiming(retryDelays: [.seconds(60)]))
    }

    @Test func aRefusedSocketSignsInAgainAtOnce() async throws {
        try await withSite { site in
            site.server.route("/api/session", signedIn("old"), signedIn("new"))
            site.server.route("/remote", .init(status: "421 Misdirected Request"))
            let connection = try makeConnection(site.access)
            defer { connection.disconnect() }

            connection.connect(to: site.address)
            try await eventually { connection.status == .retrying }

            #expect(site.server.cookies("/remote") == ["__session=old", "__session=new"])
            #expect(connection.signInFailure == nil)
        }
    }

    @Test func aWrongPasswordStopsTheConnection() async throws {
        try await withSite { site in
            site.server.route("/api/session", .init(status: "401 Unauthorized"))
            let connection = try makeConnection(site.access)

            connection.connect(to: site.address)
            try await eventually { connection.signInFailure == .wrongPassword }

            #expect(connection.status == .offline)
            #expect(site.server.requestCount("/remote") == 0)
        }
    }
}
