import SwiftUI

struct ServerView: View {
    private static let unreachable = "Cannot reach the server. Check the address, and that Player is allowed to use the local network."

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
                    fill(from: server.address)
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
            announce(status == .retrying ? Self.unreachable : status.title)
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

            if app.connection.status == .retrying {
                Text(Self.unreachable)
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

        fill(from: server)
    }

    private func fill(from server: ServerAddress) {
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
        app.connect(to: server)
    }

    private func report(_ message: String) {
        error = message
        announce(message)
    }
}
