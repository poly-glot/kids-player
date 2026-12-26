import SwiftUI

struct SyncSection: View {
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
            .reduce(0) { $0 + $1.value }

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
            let videos = count == 1 ? String(localized: "1 video is") : String(localized: "\(count) videos are")

            return String(localized: "\(videos) on this iPhone. New videos join a playlist only once you add them in Profiles.")
        case .failed:
            return String(localized: "Sync failed. Check the server and try again.")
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

#if DEBUG
#Preview("No server") {
    PreviewApp(.empty) { _ in
        Form {
            SyncSection()
        }
    }
}

#Preview("Server saved") {
    PreviewApp(.downloaded, prepare: { $0.showConnection(.offline) }) { _ in
        Form {
            SyncSection()
        }
    }
}

#Preview("Getting the video list") {
    PreviewApp(.empty, prepare: { $0.showSync() }) { _ in
        Form {
            SyncSection()
        }
    }
}

#Preview("Saving videos") {
    PreviewApp(.downloaded, prepare: { $0.showSync() }) { _ in
        Form {
            SyncSection()
        }
    }
}
#endif
