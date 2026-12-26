import SwiftUI

struct ControlsOverlay<ShelfDrag: Gesture>: View {
    private static var skipSeconds: Double { 10 }

    @Environment(AppModel.self) private var app

    let layout: PlayerLayout
    @Binding var isScrubbing: Bool
    @Binding var stage: CGRect
    let shelfDrag: ShelfDrag
    let onInteraction: () -> Void
    let openProfiles: () -> Void
    let openServer: () -> Void
    let openShelf: () -> Void

    private var playback: PlaybackController { app.playback }
    private var hasVideo: Bool { playback.currentVideo != nil }

    var body: some View {
        VStack(spacing: 0) {
            header
                .highPriorityGesture(shelfDrag)
                .padding(.horizontal, layout.margin)
                .padding(.top, layout.insets.top + 8)
                .frame(minHeight: layout.isPortrait && hasVideo ? layout.portraitVideoTop : nil, alignment: .top)

            if hasVideo {
                videoStage
            } else {
                NoVideoView(openServer: openServer, openProfiles: openProfiles, openShelf: openShelf)
            }

            if layout.isPortrait && hasVideo {
                Spacer(minLength: 0)
            }

            footer
                .padding(.horizontal, layout.margin)
                .padding(.bottom, max(layout.insets.bottom, 8))
        }
        .background { scrim }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var scrim: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.65), location: 0),
                .init(color: .clear, location: 0.35),
                .init(color: .clear, location: 0.55),
                .init(color: .black.opacity(0.8), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private var header: some View {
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

                if let failure = playback.failureMessage {
                    Label(failure, systemImage: "exclamationmark.triangle.fill")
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

        return Button { act(openProfiles) } label: {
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
        .buttonStyle(OverlayButtonStyle())
        .accessibilityLabel("Profile, \(name)")
        .accessibilityInputLabels(["Profile", name])
    }

    private var serverButton: some View {
        let status = app.connection.status

        return Button { act(openServer) } label: {
            Label(status.title, systemImage: status.symbol)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 14)
        }
        .buttonStyle(OverlayButtonStyle())
        .accessibilityLabel("Server, \(status.title)")
        .accessibilityInputLabels(["Server", status.title])
    }

    private var videoStage: some View {
        transport
            .highPriorityGesture(shelfDrag)
            .frame(maxWidth: .infinity, maxHeight: layout.isPortrait ? nil : .infinity)
            .frame(height: layout.isPortrait ? layout.portraitVideoHeight : nil)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(PlayerLayout.space)) } action: { stage = $0 }
    }

    private var transport: some View {
        HStack(spacing: layout.isPortrait ? 12 : 26) {
            neighbourButton("Previous video", symbol: "backward.end.fill", video: playback.previousVideo, action: playback.previous)

            iconButton("Back 10 seconds", symbol: "gobackward.10") { playback.skip(by: -Self.skipSeconds) }
                .accessibilityInputLabels(["Back 10 seconds", "Back"])

            iconButton(
                playback.isPlaying ? "Pause" : "Play",
                symbol: playback.isPlaying ? "pause.fill" : "play.fill",
                diameter: 72,
                action: playback.toggle
            )

            iconButton("Forward 10 seconds", symbol: "goforward.10") { playback.skip(by: Self.skipSeconds) }
                .accessibilityInputLabels(["Forward 10 seconds", "Forward"])

            neighbourButton("Next video", symbol: "forward.end.fill", video: playback.nextVideo, action: playback.next)
        }
    }

    private func neighbourButton(
        _ name: String,
        symbol: String,
        video: Video?,
        action: @escaping () -> Void
    ) -> some View {
        iconButton(video.map { "\(name), \($0.title)" } ?? name, symbol: symbol, action: action)
            .accessibilityInputLabels([name])
            .disabled(video == nil)
    }

    private func iconButton(
        _ label: String,
        symbol: String,
        diameter: CGFloat = 48,
        action: @escaping () -> Void
    ) -> some View {
        Button { act(action) } label: {
            Image(systemName: symbol)
                .font(.system(size: diameter * 0.44, weight: .semibold))
        }
        .buttonStyle(OverlayButtonStyle(diameter: diameter))
        .accessibilityLabel(label)
    }

    private var footer: some View {
        VStack(spacing: 0) {
            if hasVideo {
                SeekBar(isScrubbing: $isScrubbing)
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    repeatButton
                    Spacer(minLength: 0)
                    moreButton
                    Spacer(minLength: 0)
                    repeatButton.hidden()
                }

                VStack(spacing: 0) {
                    repeatButton
                    moreButton
                }
                .frame(maxWidth: .infinity)
            }
            .highPriorityGesture(shelfDrag)
        }
    }

    private var repeatButton: some View {
        let mode = app.library.activeProfile.repeatMode
        let isRepeating = mode == .one

        return Button {
            act { app.library.setRepeatMode(isRepeating ? .next : .one) }
        } label: {
            Label(isRepeating ? "Repeat" : "Play next", systemImage: isRepeating ? "repeat.1" : "play.square.stack")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
        }
        .buttonStyle(PlainOverlayButtonStyle())
        .accessibilityLabel(PlaybackText.endAction(mode))
        .accessibilityInputLabels([isRepeating ? "Repeat" : "Play next"])
    }

    private var moreButton: some View {
        Button { act(openShelf) } label: {
            VStack(spacing: 5) {
                Capsule()
                    .frame(width: 38, height: 4)

                Text("More videos")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
        }
        .buttonStyle(PlainOverlayButtonStyle())
    }

    private func act(_ action: () -> Void) {
        onInteraction()
        action()
    }
}

private extension RemoteConnection.Status {
    var title: String {
        switch self {
        case .offline: "Offline"
        case .connecting: "Connecting"
        case .connected: "Connected"
        }
    }

    var symbol: String {
        switch self {
        case .offline: "wifi.slash"
        case .connecting: "wifi.exclamationmark"
        case .connected: "wifi"
        }
    }
}
