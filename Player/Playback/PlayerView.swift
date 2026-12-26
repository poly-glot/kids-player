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

    private static let fadeDelay = Duration.seconds(3)
    private static let shelfAnimation = Animation.snappy(duration: 0.3)

    @Environment(AppModel.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilitySwitchControlEnabled) private var isSwitchControlRunning
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverRunning

    @State private var interactions = 0
    @State private var isAwake = true
    @State private var isScrubbing = false
    @State private var isShelfOpen = false
    @State private var sheet: Sheet?
    @State private var stage = CGRect.zero
    @GestureState(resetTransaction: Transaction(animation: shelfAnimation)) private var dragDistance: CGFloat = 0

    private var visibility: ControlsVisibility {
        ControlsVisibility(
            hasFailure: app.playback.hasFailed,
            hasVideo: app.playback.currentVideo != nil,
            isAssistiveTechnologyRunning: isVoiceOverRunning || isSwitchControlRunning,
            isAwake: isAwake,
            isPlaying: app.playback.isPlaying,
            isScrubbing: isScrubbing,
            isShelfOpen: isShelfOpen
        )
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = PlayerLayout(safeSize: geometry.size, insets: geometry.safeAreaInsets)

            ZStack(alignment: .bottom) {
                player(layout)

                shelf(layout)
            }
            .frame(width: layout.size.width, height: layout.size.height)
            .coordinateSpace(.named(PlayerLayout.space))
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
        .background(.black)
        .accessibilityAction(.magicTap) { app.playback.toggle() }
        .onChange(of: app.playback.hasFailed) { _, hasFailed in
            guard hasFailed else { return }

            announce(PlaybackText.failure)
        }
        .defersSystemGestures(on: .bottom)
        .persistentSystemOverlays(visibility.isVisible || isShelfOpen ? .automatic : .hidden)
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
            VideoSurface(player: app.playback.player)
                .frame(width: videoFrame.width, height: videoFrame.height)
                .position(x: videoFrame.midX, y: videoFrame.midY)
                .accessibilityHidden(true)

            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: videoTapped)
                .gesture(shelfDrag(layout))
                .accessibilityElement()
                .accessibilityLabel("Show controls")
                .accessibilityAddTraits(.isButton)
                .accessibilityHidden(visibility.isVisible || isShelfOpen)

            ControlsOverlay(
                layout: layout,
                isScrubbing: $isScrubbing,
                stage: $stage,
                shelfDrag: shelfDrag(layout),
                onInteraction: wake,
                openProfiles: { sheet = .profiles },
                openServer: { sheet = .server },
                openShelf: { setShelf(open: true) }
            )
            .opacity(visibility.isVisible ? 1 : 0)
            .allowsHitTesting(visibility.isVisible)
            .animation(.easeInOut(duration: 0.2), value: visibility.isVisible)
        }
    }

    private func shelf(_ layout: PlayerLayout) -> some View {
        let offset = ShelfPosition.offset(isOpen: isShelfOpen, dragged: dragDistance, height: layout.shelfHeight)

        return ShelfView(
            layout: layout,
            isOpen: $isShelfOpen,
            isShowing: offset < layout.shelfHeight,
            drag: shelfDrag(layout),
            close: { setShelf(open: false) },
            openServer: {
                setShelf(open: false)
                sheet = .server
            }
        )
        .frame(height: layout.shelfHeight)
        .offset(y: reduceMotion ? 0 : offset)
        .opacity(reduceMotion ? 1 - offset / layout.shelfHeight : 1)
        .allowsHitTesting(isShelfOpen)
        .accessibilityHidden(!isShelfOpen)
    }

    private func shelfDrag(_ layout: PlayerLayout) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($dragDistance) { drag, distance, _ in distance = drag.translation.height }
            .onEnded { drag in
                setShelf(
                    open: ShelfPosition.settlesOpen(
                        isOpen: isShelfOpen,
                        predicted: drag.predictedEndTranslation.height,
                        height: layout.shelfHeight
                    ))
            }
    }

    private func setShelf(open: Bool) {
        if isShelfOpen && !open { wake() }

        withAnimation(Self.shelfAnimation) { isShelfOpen = open }
    }

    private func videoTapped() {
        if isShelfOpen { return setShelf(open: false) }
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
