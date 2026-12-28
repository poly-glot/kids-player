import SwiftUI

struct PlayerHeader: View {
    @Environment(AppModel.self) private var app

    let layout: PlayerLayout
    let onInteraction: () -> Void
    let openProfiles: () -> Void
    let openServer: () -> Void

    private var playback: PlaybackController { app.playback }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !layout.isPortrait {
                HStack(spacing: 12) {
                    titles.frame(minWidth: 180, maxWidth: .infinity, alignment: .leading)
                    accountButtons
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                titles
                accountButtons
            }

            VStack(alignment: .leading, spacing: 10) {
                titles
                profileButton
                serverButton
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var titles: some View {
        if let video = playback.currentVideo {
            VStack(alignment: .leading, spacing: 4) {
                Text(video.title)
                    .font(.headline)
                    .lineLimit(2)
                    .accessibilityAddTraits(.isHeader)

                if playback.hasFailed {
                    Label(PlaybackText.failure, systemImage: "exclamationmark.triangle.fill")
                        .font(.subheadline)
                }
            }
            .foregroundStyle(.white)
            .frame(idealWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    private var accountButtons: some View {
        HStack(spacing: 10) {
            profileButton
            serverButton
        }
    }

    private var profileButton: some View {
        let name = app.library.activeProfile.name

        return Button(action: openProfiles) {
            HStack(spacing: 8) {
                Text(name.prefix(1).uppercased())
                    .font(.footnote.bold())
                    .foregroundStyle(Color.onAccent)
                    .padding(5)
                    .frame(minWidth: 28, minHeight: 28)
                    .background(.tint, in: .circle)

                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.leading, 8)
            .padding(.trailing, 14)
        }
        .buttonStyle(DoubleTapOverlayButtonStyle(onSingleTap: onInteraction))
        .accessibilityLabel("Profile, \(name)")
        .accessibilityInputLabels([String(localized: "Profile"), name])
    }

    private var serverButton: some View {
        let status = app.connection.status

        return Button(action: openServer) {
            Label(status.title, systemImage: status.symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 14)
        }
        .buttonStyle(DoubleTapOverlayButtonStyle(onSingleTap: onInteraction))
        .accessibilityLabel("Server, \(status.title)")
        .accessibilityInputLabels([String(localized: "Server"), status.title])
    }
}

private extension RemoteConnection.Status {
    var symbol: String {
        switch self {
        case .offline: "wifi.slash"
        case .connecting, .retrying: "wifi.exclamationmark"
        case .connected: "wifi"
        }
    }
}

#if DEBUG
private struct HeaderPreview: View {
    var library = PreviewLibrary.downloaded
    var prepare: (AppModel) -> Void = { _ in }

    var body: some View {
        PreviewApp(library, prepare: prepare) { _ in
            PreviewLayout { layout in
                PlayerHeader(layout: layout, onInteraction: {}, openProfiles: {}, openServer: {})
                    .padding(.horizontal, layout.margin)
                    .padding(.top, layout.insets.top + 8)
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }
}

#Preview("With video") { HeaderPreview() }

#Preview("With video, landscape", traits: .landscapeLeft) { HeaderPreview() }

#Preview("Long title") {
    HeaderPreview(prepare: { app in
        guard let longest = app.library.playlist.last else { return }

        app.playback.load(longest, autoplay: false)
    })
}

#Preview("Playback failed") { HeaderPreview(library: .unplayable) }

#Preview("No video") { HeaderPreview(library: .empty) }

#Preview("Connecting") { HeaderPreview(prepare: { $0.showConnection(.connecting) }) }

#Preview("Connected") { HeaderPreview(prepare: { $0.showConnection(.connected) }) }
#endif
