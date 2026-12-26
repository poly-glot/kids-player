#if DEBUG
import SwiftUI

struct PreviewApp<Content: View>: View {
    @State private var app: AppModel?

    private let content: (AppModel) -> Content

    init(
        _ library: PreviewLibrary,
        prepare: (AppModel) -> Void = { _ in },
        @ViewBuilder content: @escaping (AppModel) -> Content
    ) {
        let app = library.makeApp()

        if let app { prepare(app) }

        _app = State(initialValue: app)
        self.content = content
    }

    var body: some View {
        if let app {
            content(app)
                .environment(app)
                .preferredColorScheme(.dark)
        } else {
            Text("The preview library could not be created.")
        }
    }
}

struct PreviewLayout<Content: View>: View {
    @ViewBuilder let content: (PlayerLayout) -> Content

    var body: some View {
        GeometryReader { geometry in
            let layout = PlayerLayout(safeSize: geometry.size, insets: geometry.safeAreaInsets)

            content(layout)
                .frame(width: layout.size.width, height: layout.size.height, alignment: .bottom)
                .coordinateSpace(.named(PlayerLayout.space))
                .ignoresSafeArea()
        }
        .background(.black)
    }
}

extension AppModel {
    func showConnection(
        _ status: RemoteConnection.Status,
        host: String = "192.168.1.20",
        signInFailure: SignInFailure? = nil
    ) {
        let server = ServerAddress(host: host, port: ServerAddress.defaultPort(for: host))

        connection.showForPreview(status, server: server, signInFailure: signInFailure)
    }

    func showSync(progress: Double = 0.4) {
        let waiting = library.videos.first { !library.isDownloaded($0.id) }
        let downloadProgress = waiting.map { [$0.id: progress] } ?? [:]

        showConnection(.connected)
        library.showForPreview(isSyncing: true, downloadProgress: downloadProgress)
    }

    func seekHalfway() {
        playback.seek(to: playback.duration / 2)
    }
}

nonisolated extension DiscoveredServer {
    static let previews: [DiscoveredServer] = [("Studio Mac", "192.168.1.20"), ("Living Room", "192.168.1.34")]
        .compactMap { name, host in
            ServerAddress(host: host, port: ServerAddress.defaultPort).map { DiscoveredServer(name: name, address: $0) }
        }
}
#endif
