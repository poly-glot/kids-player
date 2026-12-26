import Foundation
import Observation

@Observable
final class NetworkScanner {
    enum Phase {
        case idle
        case scanning
        case finished
    }

    enum Failure: Equatable {
        case notOnWiFi
        case localNetworkDenied
    }

    private static let concurrentProbes = 40

    private(set) var phase = Phase.idle
    private(set) var progress: Double = 0
    private(set) var found: [DiscoveredServer] = []
    private(set) var failure: Failure?

    var isScanning: Bool { phase == .scanning }
    var foundNothing: Bool { phase == .finished && found.isEmpty && failure == nil }

    @ObservationIgnored private let findHosts: () -> [String]?
    @ObservationIgnored private var sweep: Task<Void, Never>?

    init(findHosts: @escaping () -> [String]? = LocalNetwork.hosts) {
        self.findHosts = findHosts
    }

    func scan(port: Int) async {
        cancel()
        progress = 0
        found = []
        failure = nil

        guard let hosts = findHosts() else {
            failure = .notOnWiFi
            return
        }

        phase = .scanning
        let sweep = Task { await probe(hosts.compactMap { ServerAddress(host: $0, port: port) }) }
        self.sweep = sweep

        await withTaskCancellationHandler {
            await sweep.value
        } onCancel: {
            sweep.cancel()
        }

        guard self.sweep == sweep else { return }

        self.sweep = nil
        phase = .finished
    }

    func cancel() {
        sweep?.cancel()
        sweep = nil
        phase = .idle
    }

    private func probe(_ addresses: [ServerAddress]) async {
        let session = ServerProbe.makeSession()
        defer { session.invalidateAndCancel() }

        var tried = 0
        var wasDenied = false

        await runBounded(addresses, limit: Self.concurrentProbes) { address in
            await ServerProbe(address: address, session: session).run()
        } onOutput: { outcome in
            guard !Task.isCancelled else { return }

            tried += 1
            progress = Double(tried) / Double(addresses.count)

            switch outcome {
            case let .found(server): insert(server)
            case .denied: wasDenied = true
            case .nothing: break
            }
        }

        guard wasDenied, found.isEmpty, !Task.isCancelled else { return }

        failure = .localNetworkDenied
    }

    private func insert(_ server: DiscoveredServer) {
        guard !found.contains(where: { $0.id == server.id }) else { return }

        found.append(server)
        found.sort { $0.address.host.compare($1.address.host, options: .numeric) == .orderedAscending }
    }
}
