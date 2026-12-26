import SwiftUI

struct ScanSection: View {
    private static let nothingFound = String(localized: "No servers found")

    let port: String
    let reportError: (String) -> Void
    let choose: (DiscoveredServer) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var scanTask: Task<Void, Never>?

    var body: some View {
        Section {
            if app.scanner.isScanning {
                ProgressView(value: app.scanner.progress) {
                    Text("Scanning")
                }

                Button("Stop", role: .destructive, action: stop)
                    .accessibilityLabel("Stop scanning")
            } else {
                Button("Scan network for port \(port)", action: scan)
            }

            ForEach(app.scanner.found) { server in
                row(server)
            }

            if app.scanner.foundNothing {
                Text(Self.nothingFound)
            }

            if let failure = app.scanner.failure {
                Text(failure.explanation)
            }

            if app.scanner.failure == .localNetworkDenied {
                Button("Open Settings", action: openSettings)
            }
        } header: {
            Text("Find a server")
        }
        .onDisappear(perform: stopIfScanning)
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active, app.scanner.failure == .localNetworkDenied else { return }

            scan()
        }
    }

    private func row(_ server: DiscoveredServer) -> some View {
        let address = "\(server.address.host):\(server.address.port)"

        return Button {
            choose(server)
        } label: {
            DetailRow(title: server.name, detail: address)
        }
        .accessibilityLabel(server.name)
        .accessibilityValue(address)
        .accessibilityHint("Connects to this server")
    }

    private func scan() {
        guard let number = Int(port), ServerAddress.ports.contains(number) else {
            reportError(String(localized: "The port is a number from 1 to 65535."))
            return
        }

        scanTask = Task {
            await app.scanner.scan(port: number)
            guard !Task.isCancelled else { return }

            finishScan()
        }
    }

    private func finishScan() {
        if let failure = app.scanner.failure {
            announce(failure.explanation)
            return
        }

        let count = app.scanner.found.count

        guard count > 0 else {
            announce(Self.nothingFound)
            return
        }

        announce(count == 1 ? String(localized: "1 server found") : String(localized: "\(count) servers found"))
    }

    private func stop() {
        scanTask?.cancel()
        app.scanner.cancel()
    }

    private func stopIfScanning() {
        guard app.scanner.isScanning else { return }

        stop()
    }

    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }

        openURL(url)
    }
}

private extension NetworkScanner.Failure {
    var explanation: String {
        switch self {
        case .notOnWiFi: String(localized: "This iPhone is not on Wi-Fi. Join the same network as your server, then scan again.")
        case .localNetworkDenied: String(localized: "Player is not allowed to look on your network. Turn on Local Network for Player in Settings.")
        }
    }
}

#if DEBUG
#Preview("Ready to scan") {
    PreviewApp(.empty) { _ in
        Form {
            ScanSection(port: String(ServerAddress.defaultPort), reportError: { _ in }, choose: { _ in })
        }
    }
}

#Preview("Scanning") {
    PreviewApp(.empty, prepare: { $0.scanner.showForPreview(.scanning, progress: 0.4, found: Array(DiscoveredServer.previews.prefix(1))) }) { _ in
        Form {
            ScanSection(port: String(ServerAddress.defaultPort), reportError: { _ in }, choose: { _ in })
        }
    }
}

#Preview("Servers found") {
    PreviewApp(.empty, prepare: { $0.scanner.showForPreview(.finished, progress: 1, found: DiscoveredServer.previews) }) { _ in
        Form {
            ScanSection(port: String(ServerAddress.defaultPort), reportError: { _ in }, choose: { _ in })
        }
    }
}

#Preview("No servers found") {
    PreviewApp(.empty, prepare: { $0.scanner.showForPreview(.finished, progress: 1) }) { _ in
        Form {
            ScanSection(port: String(ServerAddress.defaultPort), reportError: { _ in }, choose: { _ in })
        }
    }
}

#Preview("Not on Wi-Fi") {
    PreviewApp(.empty, prepare: { $0.scanner.showForPreview(.idle, failure: .notOnWiFi) }) { _ in
        Form {
            ScanSection(port: String(ServerAddress.defaultPort), reportError: { _ in }, choose: { _ in })
        }
    }
}

#Preview("Local network denied") {
    PreviewApp(.empty, prepare: { $0.scanner.showForPreview(.finished, progress: 1, failure: .localNetworkDenied) }) { _ in
        Form {
            ScanSection(port: String(ServerAddress.defaultPort), reportError: { _ in }, choose: { _ in })
        }
    }
}
#endif
