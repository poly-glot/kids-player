import Network
import Testing

@testable import Player

struct StubServerTests {
    @Test func aPortAnotherServerAlreadyAnswersOnIsRefused() async throws {
        let first = try StubServer()
        let address = try await first.start()
        defer { first.stop() }
        let port = try #require(NWEndpoint.Port(rawValue: UInt16(address.port)))

        let second = try StubServer(port: port)
        defer { second.stop() }

        await #expect(throws: NWError.self) { try await second.start() }
    }
}
