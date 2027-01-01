import Foundation
import NIOConcurrencyHelpers
import Testing
import Vapor
@testable import App

enum SampleMP4 {
    static func make(seconds: UInt32 = 3, payload: Int = 64) -> Data {
        let header = Data(count: 12) + bigEndian(1000) + bigEndian(seconds * 1000) + Data(count: 80)

        return box("ftyp", Data("isom0000".utf8)) + box("moov", box("mvhd", header)) + box("mdat", Data(count: payload))
    }

    private static func box(_ type: String, _ content: Data) -> Data {
        bigEndian(UInt32(content.count + 8)) + Data(type.utf8) + content
    }

    private static func bigEndian(_ value: UInt32) -> Data {
        withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}

struct TimedOut: Error {}

func eventually(_ condition: () async throws -> Bool) async throws {
    for _ in 0..<150 {
        if try await condition() { return }

        try await Task.sleep(for: .milliseconds(20))
    }

    throw TimedOut()
}

final class TestSocket: Sendable {
    private let received = NIOLockedValueBox<[String]>([])
    private let socket: WebSocket

    var texts: [String] { received.withLockedValue { $0 } }

    var isClosed: Bool { socket.isClosed }

    private init(_ socket: WebSocket) {
        self.socket = socket
    }

    static func open(
        _ app: Application,
        path: String,
        origin: String = "http://127.0.0.1",
        cookie: String = "",
        onText: @escaping @Sendable (TestSocket, String) -> Void = { _, _ in }
    ) async throws -> TestSocket {
        let port = try #require(app.http.server.shared.localAddress?.port)
        let opened = app.eventLoopGroup.next().makePromise(of: TestSocket.self)

        WebSocket.connect(
            to: "ws://127.0.0.1:\(port)\(path)",
            headers: ["Cookie": cookie, "Origin": origin],
            on: app.eventLoopGroup
        ) { socket in
            let test = TestSocket(socket)
            socket.onText { _, text in
                test.received.withLockedValue { $0.append(text) }
                onText(test, text)
            }
            opened.succeed(test)
        }.cascadeFailure(to: opened)

        return try await opened.futureResult.get()
    }

    func send(_ text: String) {
        socket.send(text, promise: nil)
    }

    func close() async throws {
        try await socket.close()
    }
}

final class FakePhone: Sendable {
    private struct CommandID: Decodable {
        let id: Int
    }

    static let state = """
    "profileId":"kids","profiles":[{"id":"kids","name":"Kids"}],"repeat":"next","position":1,"duration":9,"playing":true,"downloaded":[]
    """

    private let replyBox = NIOLockedValueBox<String?>(nil)
    private let socketBox = NIOLockedValueBox<TestSocket?>(nil)
    private let lastID = NIOLockedValueBox(0)

    var reply: String? {
        get { replyBox.withLockedValue { $0 } }
        set { replyBox.withLockedValue { $0 = newValue } }
    }

    var received: [String] { socketBox.withLockedValue { $0?.texts } ?? [] }

    static func connect(to app: Application) async throws -> FakePhone {
        let phone = FakePhone()
        let socket = try await TestSocket.open(app, path: "/remote") { socket, text in phone.answer(text, on: socket) }
        phone.socketBox.withLockedValue { $0 = socket }
        socket.send(#"{"type":"hello","device":"iPhone","state":{\#(state)}}"#)

        return phone
    }

    func finishLastCommand() {
        let id = lastID.withLockedValue { $0 }
        socketBox.withLockedValue { $0 }?.send(#"{"type":"ok","id":\#(id)}"#)
    }

    func close() async throws {
        try await socketBox.withLockedValue { $0 }?.close()
    }

    private func answer(_ text: String, on socket: TestSocket) {
        guard let id = try? JSONDecoder().decode(CommandID.self, from: Data(text.utf8)).id else { return }
        if text.contains("getState") { return socket.send(#"{"type":"state","id":\#(id),\#(Self.state)}"#) }
        guard let reply else { return }

        lastID.withLockedValue { $0 = id }
        socket.send(#"{"id":\#(id),\#(reply)}"#)
    }
}

final class FakeGoogle: Client {
    let eventLoop: any EventLoop = MultiThreadedEventLoopGroup.singleton.any()

    private let tokenLifetime: Int
    private let refusal: HTTPStatus?
    private let objectsBox: NIOLockedValueBox<[String: Data]>
    private let tokenRequestsBox = NIOLockedValueBox<[ClientRequest]>([])

    var objects: [String: Data] { objectsBox.withLockedValue { $0 } }

    var tokenRequests: [ClientRequest] { tokenRequestsBox.withLockedValue { $0 } }

    init(objects: [String: Data] = [:], tokenLifetime: Int = 3600, refusal: HTTPStatus? = nil) {
        self.tokenLifetime = tokenLifetime
        self.refusal = refusal
        objectsBox = NIOLockedValueBox(objects)
    }

    func bucket(federation: GoogleFederation? = nil) -> Bucket {
        let logger = Logger(label: "test")
        let identity = GoogleIdentity(federation: federation, client: self, logger: logger)

        return Bucket(name: "films", identity: identity, client: self, logger: logger)
    }

    func delegating(to eventLoop: any EventLoop) -> any Client { self }

    func send(_ request: ClientRequest) -> EventLoopFuture<ClientResponse> {
        eventLoop.scheduleTask(in: .milliseconds(5)) { self.answer(request) }.futureResult
    }

    private func answer(_ request: ClientRequest) -> ClientResponse {
        guard request.url.host == "storage.googleapis.com" else { return giveToken(request) }
        guard request.headers.bearerAuthorization?.token == "fake-token" else { return ClientResponse(status: .unauthorized) }
        if let refusal { return ClientResponse(status: refusal) }

        let query = request.url.query ?? ""
        let names = request.url.path.split(separator: "/").map { $0.removingPercentEncoding ?? "" }

        return objectsBox.withLockedValue { objects in
            if names[0] == "upload" {
                let name = query.split(separator: "&").last?.split(separator: "=").last?.removingPercentEncoding ?? ""
                objects[name] = request.body.map { Data(buffer: $0) }
                return ClientResponse()
            }

            guard let object = objects[names[5]] else { return ClientResponse(status: .notFound) }

            switch request.method {
            case .DELETE:
                objects[names[5]] = nil
                return ClientResponse(status: .noContent)
            case .POST where query.isEmpty:
                return Self.json(#"{"done":false,"rewriteToken":"a+b/c="}"#)
            case .POST where query == "rewriteToken=a%2Bb%2Fc%3D":
                objects[names[10]] = object
                return Self.json(#"{"done":true}"#)
            case .GET where query == "alt=media":
                return Self.media(object, range: request.headers.first(name: .range))
            case .GET:
                return Self.json(#"{"size":"\#(object.count)"}"#)
            default:
                return ClientResponse(status: .badRequest)
            }
        }
    }

    private func giveToken(_ request: ClientRequest) -> ClientResponse {
        tokenRequestsBox.withLockedValue { $0.append(request) }

        return Self.json(#"{"access_token":"fake-token","expires_in":\#(tokenLifetime),"token_type":"Bearer"}"#)
    }

    private static func media(_ object: Data, range: String?) -> ClientResponse {
        guard let range else { return ClientResponse(body: ByteBuffer(data: object)) }

        let bounds = range.dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }

        return ClientResponse(status: .partialContent, body: ByteBuffer(data: object[bounds[0]...bounds[1]]))
    }

    private static func json(_ text: String) -> ClientResponse {
        ClientResponse(headers: ["Content-Type": "application/json"], body: ByteBuffer(string: text))
    }
}
