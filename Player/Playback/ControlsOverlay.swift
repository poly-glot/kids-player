import SwiftUI

struct ControlsOverlay<ShelfDrag: Gesture>: View {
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
            PlayerHeader(layout: layout, openProfiles: { act(openProfiles) }, openServer: { act(openServer) })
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

    private var videoStage: some View {
        TransportControls(isPortrait: layout.isPortrait, onInteraction: onInteraction)
            .highPriorityGesture(shelfDrag)
            .frame(maxWidth: .infinity, maxHeight: layout.isPortrait ? nil : .infinity)
            .frame(height: layout.isPortrait ? layout.portraitVideoHeight : nil)
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(PlayerLayout.space))
            } action: {
                stage = $0
            }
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
        Button {
            act(openShelf)
        } label: {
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
                shelfDrag: DragGesture(),
                onInteraction: {},
                openProfiles: {},
                openServer: {},
                openShelf: {}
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
                shelfDrag: DragGesture(),
                onInteraction: {},
                openProfiles: {},
                openServer: {},
                openShelf: {}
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
                shelfDrag: DragGesture(),
                onInteraction: {},
                openProfiles: {},
                openServer: {},
                openShelf: {}
            )
        }
    }
}
#endif
