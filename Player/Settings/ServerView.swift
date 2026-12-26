import SwiftUI

struct ServerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var host = ""
    @State private var port = String(ServerAddress.defaultPort)
    @State private var error: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationStack {
            Form {
                addressSection
                statusSection
                ScanSection(port: port, reportError: report) { server in
                    host = server.address.host
                    port = String(server.address.port)
                    connect()
                }
                SyncSection()
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Server")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear(perform: prefill)
        .onChange(of: app.connection.status) { _, status in
            announce(status.title)
        }
    }

    private var addressSection: some View {
        Section {
            field("Address", placeholder: "192.168.1.10", text: $host)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            field("Port", placeholder: String(ServerAddress.defaultPort), text: $port)
                .keyboardType(.numberPad)

            Button("Connect", action: connect)

            if let error {
                Text(error)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Address")
        } footer: {
            Text("Use an IP address or a .local name.")
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent("Status", value: app.connection.status.title)
                .accessibilityElement(children: .combine)

            if app.connection.hasFailed {
                Text("Cannot reach the server. Check the address, and that Player is allowed to use the local network.")
                    .foregroundStyle(.secondary)
            }

            if app.connection.status != .offline {
                Button("Disconnect", role: .destructive) { app.connection.disconnect() }
            }
        }
    }

    private func field(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            TextField(label, text: text, prompt: Text(placeholder))
                .focused($isTyping)
                .accessibilityLabel(label)
        }
    }

    private func prefill() {
        guard let server = app.connection.server else { return }

        host = server.host
        port = String(server.port)
    }

    private func connect() {
        guard let number = Int(port), let server = ServerAddress(host: host, port: number) else {
            report("Check the address and port. The port is a number from 1 to 65535.")
            return
        }

        error = nil
        isTyping = false
        app.connection.connect(to: server)
    }

    private func report(_ message: String) {
        error = message
        announce(message)
    }
}

private struct ScanSection: View {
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

private struct SyncSection: View {
    private enum Outcome {
        case succeeded
        case failed
    }

    @Environment(AppModel.self) private var app

    @State private var outcome: Outcome?

    var body: some View {
        Section {
            Button("Sync video list", action: sync)
                .disabled(app.connection.server == nil || app.library.isSyncing)

            if app.library.isSyncing {
                progress
            } else if let outcome {
                Text(message(for: outcome))
            }
        } header: {
            Text("Videos")
        } footer: {
            if app.connection.server == nil {
                Text("Connect to a server first.")
            }
        }
    }

    private var progress: some View {
        let total = app.library.videos.count
        let saved = savedCount
        let partial = app.library.downloadProgress
            .filter { !app.library.isDownloaded($0.key) }
            .reduce(0) { $0 + min(max($1.value, 0), 1) }

        return ProgressView(value: min(Double(saved) + partial, Double(total)), total: Double(max(total, 1))) {
            Text(total == 0 ? "Getting the video list" : "Saved \(saved) of \(total) videos")
        }
    }

    private var savedCount: Int {
        app.library.videos.count { app.library.isDownloaded($0.id) }
    }

    private func message(for outcome: Outcome) -> String {
        switch outcome {
        case .succeeded:
            let count = savedCount
            let videos = count == 1 ? "1 video is" : "\(count) videos are"

            return "\(videos) on this iPhone. New videos join a playlist only once you add them in Profiles."
        case .failed:
            return "Sync failed. Check the server and try again."
        }
    }

    private func sync() {
        guard let server = app.connection.server else { return }

        outcome = nil
        Task {
            do {
                try await app.library.sync(from: server)
                finish(.succeeded)
            } catch {
                finish(.failed)
            }
        }
    }

    private func finish(_ result: Outcome) {
        outcome = result
        announce(message(for: result))
    }
}

private func announce(_ message: String) {
    AccessibilityNotification.Announcement(message).post()
}

private extension NetworkScanner.Failure {
    var explanation: String {
        switch self {
        case .notOnWiFi: "This iPhone is not on Wi-Fi. Join the same network as your server, then scan again."
        case .localNetworkDenied: "Player is not allowed to look on your network. Turn on Local Network for Player in Settings."
        }
    }
}
