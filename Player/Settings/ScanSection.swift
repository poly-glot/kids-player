import SwiftUI

struct ScanSection: View {
    let port: String
    let reportError: (String) -> Void
    let choose: (DiscoveredServer) -> Void

    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var scanTask: Task<Void, Never>?
    @State private var foundNothing = false

    var body: some View {
        Section {
            if app.scanner.isScanning {
                ProgressView(value: min(max(app.scanner.progress, 0), 1)) {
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

            if foundNothing {
                Text("No servers found")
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

        return Button { choose(server) } label: {
            VStack(alignment: .leading) {
                Text(server.name)
                    .foregroundStyle(Color.primary)

                Text(address)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
        .accessibilityLabel(server.name)
        .accessibilityValue(address)
        .accessibilityHint("Connects to this server")
    }

    private func scan() {
        guard let number = Int(port), (1...65_535).contains(number) else {
            reportError("The port is a number from 1 to 65535.")
            return
        }

        foundNothing = false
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
        foundNothing = count == 0

        guard count > 0 else {
            announce("No servers found")
            return
        }

        announce(count == 1 ? "1 server found" : "\(count) servers found")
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
        case .notOnWiFi: "This iPhone is not on Wi-Fi. Join the same network as your server, then scan again."
        case .localNetworkDenied: "Player is not allowed to look on your network. Turn on Local Network for Player in Settings."
        }
    }
}
