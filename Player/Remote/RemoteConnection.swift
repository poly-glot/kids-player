import Foundation
import Observation
import os

@Observable
final class RemoteConnection {
    enum Status: Equatable {
        case offline
        case connecting
        case retrying
        case connected

        var title: String {
            switch self {
            case .offline: String(localized: "Offline")
            case .connecting, .retrying: String(localized: "Connecting")
            case .connected: String(localized: "Connected")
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
    private(set) var signInFailure: SignInFailure?

    @ObservationIgnored let events: AsyncStream<Event>

    @ObservationIgnored private let access: ServerAccess
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let timing: RemoteTiming
    @ObservationIgnored private let eventSink: AsyncStream<Event>.Continuation
    @ObservationIgnored private var link: Task<Void, Never>?
    @ObservationIgnored private var openSocket: URLSessionWebSocketTask?

    init(defaults: UserDefaults, access: ServerAccess = ServerAccess(), timing: RemoteTiming = RemoteTiming()) {
        self.access = access
        self.defaults = defaults
        self.timing = timing
        (events, eventSink) = AsyncStream.makeStream()
        server = defaults.data(forKey: DefaultsKey.server).flatMap {
            do {
                return try JSONDecoder().decode(ServerAddress.self, from: $0)
            } catch {
                Log.remote.error("Saved server could not be read: \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .public)")
                return nil
            }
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
        Log.remote.info("Disconnected by the user")
        defaults.set(true, forKey: DefaultsKey.isDisconnectedByUser)
        closeLink()
    }

    func resume() {
        guard link == nil, let server, !defaults.bool(forKey: DefaultsKey.isDisconnectedByUser) else { return }

        openLink(to: server)
    }

    func suspend() {
        Log.remote.info("Connection suspended")
        closeLink()
    }

    func send(_ reply: RemoteReply) {
        guard let openSocket else {
            Log.remote.debug("Reply dropped: no open socket")
            return
        }

        do {
            let data = try JSONEncoder().encode(reply)

            openSocket.send(.string(String(decoding: data, as: UTF8.self))) { @Sendable error in
                guard let error else { return }

                Log.remote.error("Sending a reply failed: \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .public)")
            }
        } catch {
            Log.remote.error("Encoding a reply failed: \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .public)")
        }
    }

    private func openLink(to server: ServerAddress) {
        signInFailure = nil
        status = .connecting
        Log.remote.info("Connecting to \(server.host, privacy: .private(mask: .hash))")

        link = Task { [weak self, access, timing] in
            var failures = 0

            while !Task.isCancelled {
                let refusal = await Self.signInFailure {
                    try await access.perform(on: server) { route in
                        guard let url = route.address.remoteURL else {
                            Log.remote.error("No socket URL for \(route.address.host, privacy: .private(mask: .hash))")
                            return
                        }

                        try await RemoteSocket(request: route.request(for: url), timing: timing).run(
                            onOpen: { openSocket in
                                failures = 0
                                self?.didOpen(openSocket)
                            },
                            onText: { self?.receive($0) }
                        )
                    }
                }

                guard !Task.isCancelled else { return }

                if let refusal {
                    Log.remote.notice("Sign-in refused: \(String(describing: refusal), privacy: .public)")
                    self?.closeLink()
                    self?.signInFailure = refusal
                    return
                }

                self?.didLoseSocket()

                let delay = timing.retryDelay(afterFailures: failures)
                Log.remote.notice("Retrying in \(delay.components.seconds, privacy: .public)s after \(failures, privacy: .public) failures")
                try? await Task.sleep(for: delay)
                failures += 1
            }
        }
    }

    private static func signInFailure(of work: () async throws -> Void) async -> SignInFailure? {
        do {
            try await work()
            return nil
        } catch {
            let refusal = error as? SignInFailure
            if refusal == nil, !Task.isCancelled {
                Log.remote.error("Connection failed: \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .private)")
            }

            return refusal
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
        Log.remote.notice("Connected")
        eventSink.yield(.opened)
    }

    private func didLoseSocket() {
        openSocket = nil
        status = .retrying
    }

    private func receive(_ text: String) {
        let data = Data(text.utf8)
        let decoder = JSONDecoder()

        let command: RemoteCommand

        do {
            command = try decoder.decode(RemoteCommand.self, from: data)
        } catch {
            let id = try? decoder.decode(CommandID.self, from: data).id
            Log.remote.error(
                "Undecodable command \(id ?? -1, privacy: .public): \(error.logCode, privacy: .public) \(error.localizedDescription, privacy: .public)")
            send(.error(id: id, .badRequest))
            return
        }

        guard let server else {
            Log.remote.error("Command \(command.id, privacy: .public) dropped: no server")
            return
        }

        eventSink.yield(.command(command, from: server))
    }
}

#if DEBUG
extension RemoteConnection {
    func showForPreview(_ status: Status, server: ServerAddress?, signInFailure: SignInFailure? = nil) {
        self.status = status
        self.server = server
        self.signInFailure = signInFailure
    }
}
#endif
