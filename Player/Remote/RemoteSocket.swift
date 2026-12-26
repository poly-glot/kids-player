import Foundation
import os

nonisolated struct RemoteTiming: Sendable {
    var retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(4), .seconds(8), .seconds(15)]
    var pingInterval: Duration = .seconds(15)
    var responseTimeout: Duration = .seconds(10)

    func retryDelay(afterFailures failures: Int) -> Duration {
        retryDelays[min(failures, retryDelays.count - 1)]
    }
}

struct RemoteSocket {
    private static let maximumMessageSize = 64 * 1024

    let request: URLRequest
    let timing: RemoteTiming

    func run(onOpen: (URLSessionWebSocketTask) -> Void, onText: (String) -> Void) async throws {
        let opening = SocketOpening()
        let session = URLSession(configuration: .ephemeral, delegate: opening, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = Self.maximumMessageSize
        socket.resume()

        guard await hasOpened(socket, opening), !Task.isCancelled else {
            let status = socket.response?.httpStatus ?? 0
            if socket.response?.isSignedOut == true {
                Log.remote.notice("Socket refused as signed out: status \(status, privacy: .public)")
                throw SignedOut()
            }

            if !Task.isCancelled {
                Log.remote.error(
                    "Socket did not open: status \(status, privacy: .public), \(socket.error?.logCode ?? "no error", privacy: .public) \(socket.error?.localizedDescription ?? "", privacy: .private)"
                )
            }

            return
        }

        let keepAlive = Task { await keepAlive(socket) }
        defer { keepAlive.cancel() }

        onOpen(socket)

        while let message = await nextMessage(from: socket), !Task.isCancelled {
            switch message {
            case let .string(text): onText(text)
            case let .data(data): onText(String(decoding: data, as: UTF8.self))
            @unknown default: continue
            }
        }
    }

    private func nextMessage(from socket: URLSessionWebSocketTask) async -> URLSessionWebSocketTask.Message? {
        do {
            return try await socket.receive()
        } catch {
            if !Task.isCancelled {
                Log.remote.error(
                    "Socket closed: code \(socket.closeCode.rawValue, privacy: .public), \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .private)"
                )
            }

            return nil
        }
    }

    private func hasOpened(_ socket: URLSessionWebSocketTask, _ opening: SocketOpening) async -> Bool {
        let deadline = cancelAfterTimeout(socket)
        defer { deadline.cancel() }

        for await _ in opening.events {
            return true
        }

        return false
    }

    private func keepAlive(_ socket: URLSessionWebSocketTask) async {
        while (try? await Task.sleep(for: timing.pingInterval)) != nil {
            let deadline = cancelAfterTimeout(socket)

            socket.sendPing { error in
                if let error {
                    Log.remote.error("Ping failed: \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .private)")
                    return
                }

                deadline.cancel()
            }
        }
    }

    private func cancelAfterTimeout(_ socket: URLSessionWebSocketTask) -> Task<Void, any Error> {
        Task { [timeout = timing.responseTimeout] in
            try await Task.sleep(for: timeout)
            Log.remote.notice("Socket timed out after \(timeout.components.seconds, privacy: .public)s")
            socket.cancel()
        }
    }
}

private nonisolated final class SocketOpening: NSObject, URLSessionWebSocketDelegate {
    let events: AsyncStream<Void>
    private let continuation: AsyncStream<Void>.Continuation

    override init() {
        (events, continuation) = AsyncStream.makeStream()
    }

    func urlSession(_ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?) {
        continuation.yield()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        continuation.finish()
    }
}
