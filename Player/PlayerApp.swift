import SwiftUI

@main
struct PlayerApp: App {
    @State private var app = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            PlayerView()
                .environment(app)
                .preferredColorScheme(.dark)
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .active: app.connection.resume()
            case .background: app.connection.suspend()
            default: break
            }
        }
        .onChange(of: app.library.playable.map(\.id), initial: true) {
            app.playlistChanged()
        }
        .onChange(of: app.connection.server) { _, server in
            app.library.cancelTransfers(notFrom: server)
        }
        .onChange(of: app.connection.status, initial: true) { _, status in
            UIApplication.shared.isIdleTimerDisabled = status == .connected
        }
    }
}
