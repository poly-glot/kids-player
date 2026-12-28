import SwiftUI

struct PlayerView: View {
    private enum Sheet: Identifiable {
        case profiles
        case server

        var id: Self { self }
    }

    private struct FadeTrigger: Equatable {
        let interactions: Int
        let neverFades: Bool
    }

    private static let fadeDelay = Duration.seconds(30)

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlRunning
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverRunning
    @Environment(\.scenePhase) private var scenePhase

    @State private var interactions = 0
    @State private var isAwake = true
    @State private var isScrubbing = false
    @State private var sheet: Sheet?
    @State private var stage = CGRect.zero

    private var visibility: ControlsVisibility {
        ControlsVisibility(
            hasFailure: app.playback.hasFailed,
            hasVideo: app.playback.currentVideo != nil,
            isAssistiveTechnologyRunning: isVoiceOverRunning || isSwitchControlRunning,
            isAwake: isAwake,
            isPlaying: app.playback.isPlaying,
            isScrubbing: isScrubbing
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = PlayerLayout(safeSize: geometry.size, insets: geometry.safeAreaInsets)

            player(layout)
                .frame(width: layout.size.width, height: layout.size.height)
                .coordinateSpace(.named(PlayerLayout.space))
                .ignoresSafeArea()
                .defersSystemGestures(on: layout.isPortrait ? [] : .bottom)
        }
        .ignoresSafeArea(.keyboard)
        .background(.black)
        .accessibilityAction(.magicTap) { app.playback.toggle() }
        .onChange(of: app.playback.hasFailed) { _, hasFailed in
            guard hasFailed else { return }

            announce(PlaybackText.failure)
        }
        .persistentSystemOverlays(visibility.isVisible ? .automatic : .hidden)
        .sheet(item: $sheet, onDismiss: wake) { sheet in
            Group {
                switch sheet {
                case .profiles: ProfilesView()
                case .server: ServerView()
                }
            }
            .environment(app)
        }
        .onChange(of: app.playback.currentVideo) { previous, _ in announceCurrentVideo(replacing: previous) }
        .task(id: FadeTrigger(interactions: interactions, neverFades: visibility.neverFades)) { await fade() }
    }

    private func player(_ layout: PlayerLayout) -> some View {
        let videoFrame = layout.videoFrame(stage: stage)

        return ZStack {
            VideoSurface(player: scenePhase == .background ? nil : app.playback.player)
                .frame(width: videoFrame.width, height: videoFrame.height)
                .position(x: videoFrame.midX, y: videoFrame.midY)
                .accessibilityHidden(true)

            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: videoTapped)
                .accessibilityElement()
                .accessibilityLabel("Show controls")
                .accessibilityAddTraits(.isButton)
                .accessibilityHidden(visibility.isVisible)

            ControlsOverlay(
                layout: layout,
                isScrubbing: $isScrubbing,
                stage: $stage,
                onInteraction: wake,
                openProfiles: { sheet = .profiles },
                openServer: { sheet = .server }
            )
            .opacity(visibility.isVisible ? 1 : 0)
            .allowsHitTesting(visibility.isVisible)
            .animation(.easeInOut(duration: 0.2), value: visibility.isVisible)
        }
    }

    private func videoTapped() {
        if visibility.neverFades { return }

        isAwake.toggle()
        interactions += 1
    }

    private func wake() {
        isAwake = true
        interactions += 1
    }

    private func fade() async {
        if visibility.neverFades {
            isAwake = true
            return
        }

        try? await Task.sleep(for: Self.fadeDelay)
        guard !Task.isCancelled else { return }

        isAwake = false
    }

    private func announceCurrentVideo(replacing previous: Video?) {
        guard let title = app.playback.currentVideo?.title, previous != nil || app.playback.isPlaying else { return }

        var announcement = AttributedString(String(localized: "Now playing, \(title)"))
        announcement.accessibilitySpeechAnnouncementPriority = .high
        AccessibilityNotification.Announcement(announcement).post()
    }
}

#if DEBUG
#Preview("Empty library") {
    PreviewApp(.empty) { _ in
        PlayerView()
    }
}

#Preview("Nothing downloaded") {
    PreviewApp(.noneDownloaded) { _ in
        PlayerView()
    }
}

#Preview("Video ready") {
    PreviewApp(.downloaded) { _ in
        PlayerView()
    }
}

#Preview("Video ready, landscape", traits: .landscapeLeft) {
    PreviewApp(.downloaded) { _ in
        PlayerView()
    }
}

#Preview("Video cannot be played") {
    PreviewApp(.unplayable) { _ in
        PlayerView()
    }
}
#endif
