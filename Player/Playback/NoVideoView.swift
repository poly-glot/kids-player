import SwiftUI

struct NoVideoView: View {
    @Environment(AppModel.self) private var app

    let openServer: () -> Void
    let openProfiles: () -> Void
    let openShelf: () -> Void

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                message
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    @ViewBuilder private var message: some View {
        if app.library.videos.isEmpty, app.library.isSyncing {
            ProgressView("Getting your videos")
                .controlSize(.large)
        } else if app.library.videos.isEmpty {
            prompt(
                String(localized: "No videos yet"),
                symbol: "film.stack",
                detail: String(localized: "Open the server screen to connect and sync your videos."),
                button: String(localized: "Open server"),
                action: openServer
            )
        } else if app.library.playlist.isEmpty {
            prompt(
                String(localized: "This playlist is empty"),
                symbol: "person.crop.rectangle.stack",
                detail: String(localized: "Choose the videos for \(app.library.activeProfile.name)."),
                button: String(localized: "Choose videos"),
                action: openProfiles
            )
        } else {
            prompt(
                String(localized: "Nothing is playing"),
                symbol: "play.rectangle",
                detail: String(localized: "Pick a video from the playlist."),
                button: String(localized: "Pick a video"),
                action: openShelf
            )
        }
    }

    private func prompt(
        _ title: String,
        symbol: String,
        detail: String,
        button: String,
        action: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.largeTitle)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)

            Text(title)
                .font(.title3.bold())
                .accessibilityAddTraits(.isHeader)

            Text(detail)
                .foregroundStyle(.white.opacity(0.8))

            Button(action: action) {
                Text(button)
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.onAccent)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(.tint, in: .capsule)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
        .foregroundStyle(.white)
        .multilineTextAlignment(.center)
    }
}

#if DEBUG
#Preview("No videos yet") {
    PreviewApp(.empty) { _ in
        NoVideoView(openServer: {}, openProfiles: {}, openShelf: {})
    }
}

#Preview("Empty playlist") {
    PreviewApp(.emptyPlaylist) { _ in
        NoVideoView(openServer: {}, openProfiles: {}, openShelf: {})
    }
}

#Preview("Nothing is playing") {
    PreviewApp(.noneDownloaded) { _ in
        NoVideoView(openServer: {}, openProfiles: {}, openShelf: {})
    }
}

#Preview("Getting your videos") {
    PreviewApp(.empty, prepare: { $0.showSync() }) { _ in
        NoVideoView(openServer: {}, openProfiles: {}, openShelf: {})
    }
}
#endif
