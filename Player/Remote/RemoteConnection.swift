import Foundation
import Observation

@Observable
final class RemoteConnection {
    enum Status: Equatable {
        case offline
        case connecting
        case retrying
        case connected

        var title: String {
            switch self {
            case .offline: "Offline"
            case .connecting, .retrying: "Connecting"
            case .connected: "Connected"
            }
        }
    }

    enum Event: Sendable {
        case opened
        case command(RemoteCommand, from: ServerAddress)
    }

    private enum DefaultsKey {
        static let server = "remote.server"
        static let isDisconnectedByUser = "remote.isDisconnectedByUser"
    }

    private struct CommandID: Decodable {
        let id: Int
    }

    private(set) var status: Status = .offline
    private(set) var server: ServerAddress?

    @ObservationIgnored let events: AsyncStream<Event>

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: RemoteTiming
    @ObservationIgnored private let eventSink: AsyncStream<Event>.Continuation
    @ObservationIgnored private var link: Task<Void, Never>?
    @ObservationIgnored private var openSocket: URLSessionWebSocketTask?

    init(defaults: UserDefaults, timing: RemoteTiming = RemoteTiming()) {
        self.defaults = defaults
        self.timing = timing
        (events, eventSink) = AsyncStream.makeStream()
        server = defaults.data(forKey: DefaultsKey.server).flatMap {
            try? JSONDecoder().decode(ServerAddress.self, from: $0)
        }
    }

    deinit {
        link?.cancel()
        openSocket?.cancel()
        eventSink.finish()
    }

    func connect(to server: ServerAddress) {
        self.server = server
        defaults.set(try? JSONEncoder().encode(server), forKey: DefaultsKey.server)
        defaults.set(false, forKey: DefaultsKey.isDisconnectedByUser)

        closeLink()
        openLink(to: server)
    }

    func disconnect() {
        defaults.set(true, forKey: DefaultsKey.isDisconnectedByUser)
        closeLink()
    }

    func resume() {
        guard link == nil, let server, !defaults.bool(forKey: DefaultsKey.isDisconnectedByUser) else { return }

        openLink(to: server)
    }

    func suspend() {
        closeLink()
    }

    func send(_ reply: RemoteReply) {
        guard let openSocket, let data = try? JSONEncoder().encode(reply) else { return }

        openSocket.send(.string(String(decoding: data, as: UTF8.self))) { _ in }
    }

    private func openLink(to server: ServerAddress) {
        guard let url = server.remoteURL else { return }

        status = .connecting
        let socket = RemoteSocket(url: url, timing: timing)

        link = Task { [weak self, timing] in
            var failures = 0

            while !Task.isCancelled {
                await socket.run(
                    onOpen: { openSocket in
                        failures = 0
                        self?.didOpen(openSocket)
                    },
                    onText: { self?.receive($0) }
                )

                guard !Task.isCancelled else { return }

                self?.didLoseSocket()
                try? await Task.sleep(for: timing.retryDelay(afterFailures: failures))
                failures += 1
            }
        }
    }

    private func closeLink() {
        link?.cancel()
        link = nil
        openSocket?.cancel(with: .goingAway, reason: nil)
        openSocket = nil
        status = .offline
    }

    private func didOpen(_ socket: URLSessionWebSocketTask) {
        openSocket = socket
        status = .connected
        eventSink.yield(.opened)
    }

    private func didLoseSocket() {
        openSocket = nil
        status = .retrying
    }

    private func receive(_ text: String) {
        let data = Data(text.utf8)
        let decoder = JSONDecoder()

        guard let command = try? decoder.decode(RemoteCommand.self, from: data) else {
            let id = try? decoder.decode(CommandID.self, from: data).id
            send(.error(id: id, .badRequest))
            return
        }

        guard let server else { return }

        eventSink.yield(.command(command, from: server))
    }
}
