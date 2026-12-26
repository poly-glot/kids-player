import SwiftUI

@main
struct PlayerApp: App {
    @State private var app: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let app = AppModel()
        app.library.downloadInBackground(identifier: LaunchStorage.current.downloadSessionID)

        _app = State(initialValue: app)
    }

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
        .onChange(of: app.connection.status, initial: true) { _, status in
            UIApplication.shared.isIdleTimerDisabled = status == .connected
        }
        .backgroundTask(.urlSession(LaunchStorage.current.downloadSessionID)) {
            await app.library.finishBackgroundEvents()
        }
    }
}
