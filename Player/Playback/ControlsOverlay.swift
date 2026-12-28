import SwiftUI

struct ControlsOverlay: View {
    @Environment(AppModel.self) private var app

    let layout: PlayerLayout
    @Binding var isScrubbing: Bool
    @Binding var stage: CGRect
    let onInteraction: () -> Void
    let openProfiles: () -> Void
    let openServer: () -> Void

    private var playback: PlaybackController { app.playback }
    private var hasVideo: Bool { playback.currentVideo != nil }

    var body: some View {
        VStack(spacing: 0) {
            PlayerHeader(
                layout: layout,
                onInteraction: onInteraction,
                openProfiles: { act(openProfiles) },
                openServer: { act(openServer) }
            )
            .padding(.horizontal, layout.margin)
            .padding(.top, layout.insets.top + 8)
            .frame(minHeight: layout.isPortrait && hasVideo ? layout.portraitVideoTop : nil, alignment: .top)

            if hasVideo {
                videoStage

                timeline
                    .padding(.horizontal, layout.margin)
            } else {
                NoVideoView(openServer: openServer, openProfiles: openProfiles)
            }

            if app.library.playlist.isEmpty {
                Color.clear
                    .frame(height: max(layout.insets.bottom, 8))
            } else {
                ShelfView(layout: layout, onInteraction: onInteraction, openServer: { act(openServer) })
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background { scrim }
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var scrim: some View {
        LinearGradient(
            stops: [
                .init(color: .black.opacity(0.65), location: 0),
                .init(color: .clear, location: 0.35),
                .init(color: .clear, location: 0.45),
                .init(color: .black.opacity(0.8), location: 1)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .allowsHitTesting(false)
    }

    private var videoStage: some View {
        TransportControls(onInteraction: onInteraction)
            .padding(.horizontal, layout.margin)
            .frame(maxWidth: .infinity, maxHeight: layout.isPortrait ? nil : .infinity)
            .frame(height: layout.isPortrait ? layout.portraitVideoHeight : nil)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(PlayerLayout.space))
            } action: {
                stage = $0
            }
    }

    private var timeline: some View {
        HStack(spacing: 8) {
            playButton

            SeekBar(isScrubbing: $isScrubbing)

            repeatButton
        }
    }

    private var playButton: some View {
        Button {
            act(playback.toggle)
        } label: {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.title2.weight(.semibold))
        }
        .buttonStyle(PlainOverlayButtonStyle())
        .accessibilityLabel(playback.isPlaying ? String(localized: "Pause") : String(localized: "Play"))
    }

    private var repeatButton: some View {
        let mode = app.library.activeProfile.repeatMode
        let isRepeating = mode == .one

        return Button {
            act { app.library.setRepeatMode(isRepeating ? .next : .one) }
        } label: {
            Image(systemName: isRepeating ? "repeat.1" : "play.square.stack")
                .font(.body.weight(.semibold))
        }
        .buttonStyle(PlainOverlayButtonStyle())
        .accessibilityLabel(PlaybackText.endAction(mode))
        .accessibilityInputLabels([isRepeating ? "Repeat" : "Play next"])
    }

    private func act(_ action: () -> Void) {
        onInteraction()
        action()
    }
}

#if DEBUG
#Preview("Video ready") {
    @Previewable @State var isScrubbing = false
    @Previewable @State var stage = CGRect.zero

    PreviewApp(.downloaded) { _ in
        PreviewLayout { layout in
            ControlsOverlay(
                layout: layout,
                isScrubbing: $isScrubbing,
                stage: $stage,
                onInteraction: {},
                openProfiles: {},
                openServer: {}
            )
        }
    }
}

#Preview("Video ready, landscape", traits: .landscapeLeft) {
    @Previewable @State var isScrubbing = false
    @Previewable @State var stage = CGRect.zero

    PreviewApp(.downloaded) { _ in
        PreviewLayout { layout in
            ControlsOverlay(
                layout: layout,
                isScrubbing: $isScrubbing,
                stage: $stage,
                onInteraction: {},
                openProfiles: {},
                openServer: {}
            )
        }
    }
}

#Preview("No video") {
    @Previewable @State var isScrubbing = false
    @Previewable @State var stage = CGRect.zero

    PreviewApp(.empty) { _ in
        PreviewLayout { layout in
            ControlsOverlay(
                layout: layout,
                isScrubbing: $isScrubbing,
                stage: $stage,
                onInteraction: {},
                openProfiles: {},
                openServer: {}
            )
        }
    }
}
#endif
