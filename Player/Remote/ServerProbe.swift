import Foundation
import Network
import os

nonisolated struct ServerProbe: Sendable {
    enum Outcome: Sendable {
        case found(DiscoveredServer)
        case nothing
        case denied
    }

    private enum Reachability {
        case open
        case closed
        case denied
    }

    private static let connectTimeout: TimeInterval = 0.7
    private static let infoTimeout: TimeInterval = 2
    private static let maximumInfoSize = 64 * 1024
    private static let maximumNameLength = 60

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = infoTimeout
        configuration.timeoutIntervalForResource = infoTimeout

        return URLSession(configuration: configuration)
    }

    let address: ServerAddress
    let session: URLSession

    func run() async -> Outcome {
        switch await reachability() {
        case .closed: return .nothing
        case .denied: return .denied
        case .open: break
        }

        do {
            guard let info = try await fetchInfo(), info.app == ServerInfo.expectedApp else { return .nothing }

            return .found(DiscoveredServer(name: displayName(info.name), address: address))
        } catch {
            Log.remote.debug("No server info from \(address.host, privacy: .private(mask: .hash)): \(error.logCode, privacy: .public)")
            return .nothing
        }
    }

    private func reachability() async -> Reachability {
        guard let port = NWEndpoint.Port(String(address.port)) else { return .closed }

        let connection = NWConnection(host: NWEndpoint.Host(address.host), port: port, using: .tcp)
        defer { connection.cancel() }

        let (outcomes, continuation) = AsyncStream<Reachability>.makeStream()

        connection.pathUpdateHandler = { path in
            guard path.unsatisfiedReason == .localNetworkDenied else { return }

            continuation.yield(.denied)
        }
        connection.stateUpdateHandler = { [weak connection] state in
            switch state {
            case .ready:
                continuation.yield(.open)
            case .waiting where connection?.currentPath?.unsatisfiedReason == .localNetworkDenied:
                continuation.yield(.denied)
            case .waiting(.posix(.ECONNREFUSED)), .failed:
                continuation.yield(.closed)
            default:
                break
            }
        }

        let queue = DispatchQueue.global(qos: .userInitiated)
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectTimeout) { continuation.yield(.closed) }

        return await outcomes.first { _ in true } ?? .closed
    }

    private func fetchInfo() async throws -> ServerInfo? {
        guard let url = address.infoURL else { return nil }

        let (bytes, response) = try await session.bytes(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

        var body = Data()

        for try await byte in bytes {
            guard body.count < Self.maximumInfoSize else { return nil }

            body.append(byte)
        }

        return try JSONDecoder().decode(ServerInfo.self, from: body)
    }

    private func displayName(_ name: String) -> String {
        let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let words = name.components(separatedBy: separators).filter { !$0.isEmpty }
        let cleaned = String(words.joined(separator: " ").prefix(Self.maximumNameLength))

        return cleaned.isEmpty ? address.host : cleaned
    }
}
