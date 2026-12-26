import Foundation
import Network
import Testing
@testable import Player

@Suite(.serialized)
struct RemoteConnectionTests {
    private static let fast = RemoteTiming(
        retryDelays: [.milliseconds(20)], pingInterval: .seconds(15), responseTimeout: .seconds(5)
    )

    private func makeDefaults() throws -> UserDefaults {
        try #require(UserDefaults(suiteName: "remote-tests-\(UUID().uuidString)"))
    }

    private func makeConnection(_ defaults: UserDefaults, timing: RemoteTiming = fast) -> RemoteConnection {
        let connection = RemoteConnection(defaults: defaults, timing: timing)
        connection.makeHello = { .ok(id: 0) }
        return connection
    }

    @Test func sendsHelloThenDeliversCommandsInOrder() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        let connection = makeConnection(try makeDefaults())
        var received: [RemoteCommand] = []
        connection.onCommand = { received.append($0) }

        connection.connect(to: try server.address)
        #expect(connection.status == .connecting)
        try await eventually { server.texts.count == 1 }
        #expect(connection.status == .connected)
        #expect(server.texts.first?.contains(#""ok""#) == true)

        server.send(#"{"id":1,"type":"play"}"#)
        server.send(#"{"id":2,"type":"pause"}"#)
        try await eventually { received.count == 2 }
        #expect(received == [RemoteCommand(id: 1, action: .play), RemoteCommand(id: 2, action: .pause)])
        connection.disconnect()
    }

    @Test func saysWhenTheServerCannotBeReached() async throws {
        let server = try await WebSocketServer.start()
        let address = try server.address
        server.stop()
        let connection = makeConnection(try makeDefaults())

        connection.connect(to: address)
        try await eventually { connection.hasFailed }
        #expect(connection.status == .connecting)

        connection.disconnect()
        #expect(!connection.hasFailed)
    }

    @Test func keepsRepliesInOrder() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        let connection = makeConnection(try makeDefaults())
        connection.connect(to: try server.address)
        try await eventually { connection.status == .connected }

        (1...50).forEach { connection.send(.ok(id: $0)) }
        try await eventually { server.texts.count == 51 }

        #expect(server.replies.compactMap { $0["id"] as? Int } == Array(0...50))
        connection.disconnect()
    }

    @Test func malformedMessagesGetAnErrorAndStayConnected() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        let connection = makeConnection(try makeDefaults())
        connection.connect(to: try server.address)
        try await eventually { server.texts.count == 1 }

        server.send("nonsense")
        server.send(#"{"id":9,"type":"explode"}"#)
        server.send(Data([1, 2, 3]))
        server.send(#"{"id":10,"type":"seek"}"#)
        try await eventually { server.texts.count == 5 }

        let errors = server.replies.dropFirst()
        #expect(errors.allSatisfy { $0["reason"] as? String == "bad_request" })
        #expect(errors.map { $0["id"] as? Int } == [nil, 9, nil, 10])
        #expect(connection.status == .connected)
        #expect(server.acceptedCount == 1)
        connection.disconnect()
    }

    @Test func reconnectsAfterTheServerDropsIt() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        let connection = makeConnection(try makeDefaults())
        connection.connect(to: try server.address)
        try await eventually { server.texts.count == 1 }

        server.dropClients()
        try await eventually { server.texts.count == 2 && connection.status == .connected }

        #expect(server.acceptedCount == 2)
        connection.disconnect()
    }

    @Test func reconnectsWhenPingsGoUnanswered() async throws {
        let server = try await WebSocketServer.start(answersPings: false)
        defer { server.stop() }
        let timing = RemoteTiming(
            retryDelays: [.milliseconds(20)], pingInterval: .milliseconds(50), responseTimeout: .milliseconds(300)
        )
        let connection = makeConnection(try makeDefaults(), timing: timing)
        connection.connect(to: try server.address)

        try await eventually { server.acceptedCount >= 2 }
        connection.disconnect()
    }

    @Test func staysConnectedWhilePingsAreAnswered() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        let timing = RemoteTiming(
            retryDelays: [.milliseconds(20)], pingInterval: .milliseconds(50), responseTimeout: .milliseconds(300)
        )
        let connection = makeConnection(try makeDefaults(), timing: timing)
        connection.connect(to: try server.address)
        try await eventually { connection.status == .connected }

        try await Task.sleep(for: .milliseconds(800))

        #expect(connection.status == .connected)
        #expect(server.acceptedCount == 1)
        connection.disconnect()
    }

    @Test func disconnectStaysOfflineAcrossResumeAndRelaunch() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        let defaults = try makeDefaults()
        let connection = makeConnection(defaults)
        connection.connect(to: try server.address)
        try await eventually { connection.status == .connected }

        connection.disconnect()
        connection.resume()
        #expect(connection.status == .offline)

        let relaunched = makeConnection(defaults)
        relaunched.resume()
        #expect(relaunched.status == .offline)
        #expect(relaunched.server == (try server.address))
        try await eventually { server.openCount == 0 }

        relaunched.connect(to: try server.address)
        try await eventually { relaunched.status == .connected }
        relaunched.disconnect()
    }

    @Test func suspendClosesAndResumeReconnects() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        let connection = makeConnection(try makeDefaults())
        connection.connect(to: try server.address)
        try await eventually { connection.status == .connected }

        connection.suspend()
        #expect(connection.status == .offline)
        try await eventually { server.openCount == 0 }

        connection.resume()
        connection.resume()
        try await eventually { connection.status == .connected }
        #expect(server.acceptedCount == 2)
        connection.disconnect()
    }

    @Test func replacedConnectionIsIgnored() async throws {
        let old = try await WebSocketServer.start()
        let new = try await WebSocketServer.start()
        defer {
            old.stop()
            new.stop()
        }
        let connection = makeConnection(try makeDefaults())
        var received: [Int] = []
        connection.onCommand = { received.append($0.id) }
        connection.connect(to: try old.address)
        try await eventually { connection.status == .connected }

        old.send(#"{"id":1,"type":"play"}"#)
        connection.connect(to: try new.address)
        old.send(#"{"id":2,"type":"play"}"#)
        try await eventually { new.texts.count == 1 }
        old.dropClients()
        new.send(#"{"id":3,"type":"play"}"#)
        try await eventually { !received.isEmpty }
        try await Task.sleep(for: .milliseconds(100))

        #expect(received == [3])
        #expect(connection.status == .connected)
        #expect(old.acceptedCount == 1)
        #expect(new.acceptedCount == 1)
        connection.disconnect()
    }

    @Test func releasedConnectionClosesItsSocket() async throws {
        let server = try await WebSocketServer.start()
        defer { server.stop() }
        var connection: RemoteConnection? = makeConnection(try makeDefaults())
        weak let released = connection
        connection?.connect(to: try server.address)
        try await eventually { server.texts.count == 1 }

        connection = nil

        #expect(released == nil)
        try await eventually { server.openCount == 0 }
    }

    @Test func retryDelaysGrowToTheirCap() {
        let delays = (0...6).map { RemoteTiming().retryDelay(afterFailures: $0) }

        #expect(delays == [1, 2, 4, 8, 15, 15, 15].map { Duration.seconds($0) })
    }
}

struct TimedOut: Error {}

func eventually(_ condition: () throws -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)

    while try !condition() {
        guard ContinuousClock.now < deadline else { throw TimedOut() }

        try await Task.sleep(for: .milliseconds(10))
    }
}

final class WebSocketServer {
    private let listener: NWListener
    private var clients: [NWConnection] = []
    private(set) var acceptedCount = 0
    private(set) var openCount = 0
    private(set) var texts: [String] = []

    var address: ServerAddress {
        get throws { try #require(ServerAddress(host: "127.0.0.1", port: Int(listener.port?.rawValue ?? 0))) }
    }

    var replies: [[String: Any]] {
        texts.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
    }

    static func start(answersPings: Bool = true) async throws -> WebSocketServer {
        let server = try WebSocketServer(answersPings: answersPings)
        try await eventually { server.listener.state == .ready }
        return server
    }

    private init(answersPings: Bool) throws {
        let options = NWProtocolWebSocket.Options()
        options.autoReplyPing = answersPings
        let parameters = NWParameters.tcp
        parameters.defaultProtocolStack.applicationProtocols.insert(options, at: 0)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] client in
            MainActor.assumeIsolated { self?.accept(client) }
        }
        listener.start(queue: .main)
    }

    func send(_ text: String) {
        send(Data(text.utf8), opcode: .text)
    }

    func send(_ data: Data) {
        send(data, opcode: .binary)
    }

    func dropClients() {
        clients.forEach { $0.forceCancel() }
        clients = []
    }

    func stop() {
        listener.cancel()
        dropClients()
    }

    private func send(_ data: Data, opcode: NWProtocolWebSocket.Opcode) {
        let context = NWConnection.ContentContext(
            identifier: "message", metadata: [NWProtocolWebSocket.Metadata(opcode: opcode)]
        )
        clients.last?.send(content: data, contentContext: context, completion: .idempotent)
    }

    private func accept(_ client: NWConnection) {
        acceptedCount += 1
        openCount += 1
        clients.append(client)
        client.start(queue: .main)
        receive(from: client)
    }

    private func receive(from client: NWConnection) {
        client.receiveMessage { [weak self] data, context, _, error in
            MainActor.assumeIsolated {
                let metadata = context?.protocolMetadata(definition: NWProtocolWebSocket.definition)
                let opcode = (metadata as? NWProtocolWebSocket.Metadata)?.opcode

                guard error == nil, let opcode, opcode != .close else {
                    self?.openCount -= 1
                    client.cancel()
                    return
                }

                if opcode == .text, let data {
                    self?.texts.append(String(decoding: data, as: UTF8.self))
                }

                self?.receive(from: client)
            }
        }
    }
}
