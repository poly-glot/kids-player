import SwiftUI

struct ServerView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var host = ServerAddress.suggestedHost
    @State private var password = ""
    @State private var port = ""
    @State private var error: String?
    @FocusState private var isTyping: Bool

    var body: some View {
        NavigationStack {
            Form {
                addressSection
                statusSection
                ScanSection(port: scanPort, reportError: report) { server in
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
            announce(app.connection.signInFailure?.explanation ?? (status == .retrying ? unreachable : status.title))
        }
    }

    private var addressSection: some View {
        Section {
            field(String(localized: "Address"), placeholder: ServerAddress.suggestedHost, text: $host)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            field(String(localized: "Port"), placeholder: String(ServerAddress.defaultPort(for: host)), text: $port)
                .keyboardType(.numberPad)

            if let enteredServer, enteredServer.isPublic {
                let isSaved = app.access.hasPassword(for: enteredServer)
                let passwordPlaceholder = isSaved ? String(localized: "Saved") : String(localized: "Control panel password")

                field(String(localized: "Password"), placeholder: passwordPlaceholder, text: $password, isSecure: true)
                    .textContentType(.password)
            }

            Button("Connect", action: connect)

            if let error = error ?? app.connection.signInFailure?.explanation {
                Text(error)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("Address")
        } footer: {
            Text("Use a web address such as \(ServerAddress.suggestedHost), an IP address or a .local name. Leave the port empty for the usual one.")
        }
    }

    private var statusSection: some View {
        Section {
            LabeledContent("Status", value: app.connection.status.title)
                .accessibilityElement(children: .combine)

            if app.connection.status == .retrying {
                Text(unreachable)
                    .foregroundStyle(.secondary)
            }

            if app.connection.status != .offline {
                Button("Disconnect", role: .destructive) { app.connection.disconnect() }
            }
        }
    }

    private var enteredServer: ServerAddress? {
        guard let number = port.isEmpty ? ServerAddress.defaultPort(for: host) : Int(port) else { return nil }

        return ServerAddress(host: host, port: number)
    }

    private var scanPort: String {
        port.isEmpty || enteredServer?.isPublic == true ? String(ServerAddress.defaultPort) : port
    }

    private var unreachable: String {
        let advice =
            app.connection.server?.isPublic == true
            ? String(localized: "your internet connection")
            : String(localized: "that Player is allowed to use the local network")

        return String(localized: "Cannot reach the server. Check the address, and \(advice).")
    }

    private func field(_ label: String, placeholder: String, text: Binding<String>, isSecure: Bool = false) -> some View {
        VStack(alignment: .leading) {
            Text(label)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .accessibilityHidden(true)

            Group {
                if isSecure {
                    SecureField(label, text: text, prompt: Text(placeholder))
                } else {
                    TextField(label, text: text, prompt: Text(placeholder))
                }
            }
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
        port = server.port == ServerAddress.defaultPort(for: server.host) ? "" : String(server.port)
    }

    private func connect() {
        guard let server = enteredServer else {
            report(String(localized: "Check the address and port. The port is a number from 1 to 65535."))
            return
        }

        if server.isPublic, !password.isEmpty, !app.access.setPassword(password, for: server) {
            report(String(localized: "The password could not be saved on this iPhone. Try again."))
            return
        }

        guard !server.isPublic || app.access.hasPassword(for: server) else {
            report(SignInFailure.passwordNeeded.explanation)
            return
        }

        error = nil
        password = ""
        isTyping = false
        app.connect(to: server)
    }

    private func report(_ message: String) {
        error = message
        announce(message)
    }
}

private extension SignInFailure {
    var explanation: String {
        switch self {
        case .passwordNeeded: String(localized: "Enter the password for this server. It is the one you use for the control panel.")
        case .tooManyAttempts: String(localized: "Too many sign-in attempts. Wait a minute, then try again.")
        case .wrongPassword: String(localized: "The password is wrong. Type it again and connect.")
        }
    }
}

#if DEBUG
#Preview("Offline, first run") {
    PreviewApp(.empty) { _ in
        ServerView()
    }
}

#Preview("Offline, saved server") {
    PreviewApp(.downloaded, prepare: { $0.showConnection(.offline) }) { _ in
        ServerView()
    }
}

#Preview("Connecting") {
    PreviewApp(.downloaded, prepare: { $0.showConnection(.connecting) }) { _ in
        ServerView()
    }
}

#Preview("Cannot reach the server") {
    PreviewApp(.downloaded, prepare: { $0.showConnection(.retrying) }) { _ in
        ServerView()
    }
}

#Preview("Connected") {
    PreviewApp(.downloaded, prepare: { $0.showConnection(.connected) }) { _ in
        ServerView()
    }
}

#Preview("Connected, public server") {
    PreviewApp(.downloaded, prepare: { $0.showConnection(.connected, host: ServerAddress.suggestedHost) }) { _ in
        ServerView()
    }
}

#Preview("Password needed") {
    PreviewApp(
        .empty,
        prepare: {
            $0.showConnection(.offline, host: ServerAddress.suggestedHost, signInFailure: .passwordNeeded)
        }
    ) { _ in
        ServerView()
    }
}

#Preview("Wrong password") {
    PreviewApp(
        .empty,
        prepare: {
            $0.showConnection(.offline, host: ServerAddress.suggestedHost, signInFailure: .wrongPassword)
        }
    ) { _ in
        ServerView()
    }
}

#Preview("Too many attempts") {
    PreviewApp(
        .empty,
        prepare: {
            $0.showConnection(.offline, host: ServerAddress.suggestedHost, signInFailure: .tooManyAttempts)
        }
    ) { _ in
        ServerView()
    }
}
#endif
