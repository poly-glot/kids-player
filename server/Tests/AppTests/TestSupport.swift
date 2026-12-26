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

    private static let state = """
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
