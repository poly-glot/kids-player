import Foundation
import Network
import Testing

@testable import Player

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
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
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

nonisolated struct LibraryFixture {
    private struct Manifest: Encodable {
        let videos: [Video]
        let profiles: [Profile]
        let activeProfileID: String
    }

    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)

    var videosDirectory: URL { directory.appending(path: "Videos") }

    func write(videos: [Video], profiles: [Profile], activeProfileID: String = "kids") throws {
        try FileManager.default.createDirectory(at: videosDirectory, withIntermediateDirectories: true)

        let manifest = Manifest(videos: videos, profiles: profiles, activeProfileID: activeProfileID)
        try JSONEncoder().encode(manifest).write(to: directory.appending(path: "library.json"))
    }

    func save(_ contents: String, for video: Video) throws {
        try FileManager.default.createDirectory(at: videosDirectory, withIntermediateDirectories: true)
        try Data(contents.utf8).write(to: videosDirectory.appending(path: video.localFilename))
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

nonisolated final class StubServer: @unchecked Sendable {
    struct Response: Sendable {
        var status = "200 OK"
        var headers = ""
        var body = Data()
        var stalls = false
    }

    private let listener: NWListener
    private let lock = NSLock()
    private var routes: [String: [Response]] = [:]
    private var requests: [String: [String]] = [:]
    private var held: [NWConnection] = []

    init(port: NWEndpoint.Port = .any) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        listener = try NWListener(using: parameters)
    }

    func start() async throws -> ServerAddress {
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }

        let states = AsyncStream<NWListener.State> { continuation in
            listener.stateUpdateHandler = { continuation.yield($0) }
        }
        listener.start(queue: .global())

        for await state in states {
            if case .ready = state { break }
            if case let .failed(error) = state { throw error }
        }

        return try #require(ServerAddress(host: "127.0.0.1", port: Int(listener.port?.rawValue ?? 0)))
    }

    func stop() {
        listener.cancel()
        lock.withLock { held.forEach { $0.cancel() } }
    }

    func route(_ path: String, _ responses: Response...) {
        lock.withLock { routes[path] = responses }
    }

    func cookies(_ path: String) -> [String?] {
        lock.withLock { requests[path, default: []] }.map { request in
            request.split(separator: "\r\n").first { $0.hasPrefix("Cookie: ") }.map { String($0.dropFirst(8)) }
        }
    }

    func requestCount(_ path: String) -> Int {
        lock.withLock { requests[path, default: []].count }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: .global())
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, _, _ in
            guard let self, let data else { return }

            let request = String(decoding: data, as: UTF8.self)
            let words = request.split(separator: " ")
            guard words.count > 1 else { return }

            let path = String(words[1])
            let response = lock.withLock {
                requests[path, default: []].append(request)
                held.append(connection)

                let responses = routes[path, default: [Response(status: "404 Not Found")]]
                if responses.count > 1 { routes[path] = Array(responses.dropFirst()) }

                return responses[0]
            }
            let length = response.body.count + (response.stalls ? 1000 : 0)
            let head = "HTTP/1.1 \(response.status)\r\n\(response.headers)Content-Length: \(length)\r\nConnection: close\r\n\r\n"

            connection.send(content: Data(head.utf8) + response.body, isComplete: !response.stalls, completion: .contentProcessed { _ in })
        }
    }
}
