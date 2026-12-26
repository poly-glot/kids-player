import SwiftUI

struct ShelfView<Drag: Gesture>: View {
    private enum Notice {
        case downloadFailed(Video)
        case serverNeeded(Video)

        var title: String {
            switch self {
            case let .downloadFailed(video): String(localized: "Could not download “\(video.title)”")
            case .serverNeeded: String(localized: "Connect to a server first")
            }
        }

        var message: String {
            switch self {
            case .downloadFailed: String(localized: "Check that the server is running, then try again.")
            case let .serverNeeded(video): String(localized: "“\(video.title)” is not on this iPhone yet. It has to come from your server.")
            }
        }
    }

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize
    @AccessibilityFocusState private var isTitleFocused: Bool

    let layout: PlayerLayout
    @Binding var isOpen: Bool
    let isShowing: Bool
    let drag: Drag
    let close: () -> Void
    let openServer: () -> Void

    @State private var notice: Notice?

    private var currentID: String? { app.playback.currentVideo?.id }
    private var isVertical: Bool { layout.isPortrait || typeSize.isAccessibilitySize }

    var body: some View {
        VStack(spacing: 0) {
            header

            if app.library.playlist.isEmpty {
                emptyMessage
            } else {
                videoList
            }
        }
        .foregroundStyle(.white)
        .background(Color.shelf.opacity(0.97), in: .rect(topLeadingRadius: 22, topTrailingRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape, close)
        .onChange(of: isOpen) { isTitleFocused = isOpen }
        .alert(
            notice?.title ?? "",
            isPresented: $notice.isPresent(),
            presenting: notice
        ) { notice in
            if case .serverNeeded = notice {
                Button("Open server", action: openServer)
            }

            Button("Close", role: .cancel) {}
        } message: { notice in
            Text(notice.message)
        }
    }

    private var header: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(.white.opacity(0.5))
                .frame(width: 38, height: 4)
                .padding(.top, 8)
                .accessibilityHidden(true)

            HStack(spacing: 12) {
                Text(PlaybackText.playlistTitle(app.library.activeProfile))
                    .font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityFocused($isTitleFocused)

                Button(action: close) {
                    Text("Close")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                }
                .buttonStyle(OverlayButtonStyle())
            }
            .padding(.bottom, 6)
        }
        .padding(.horizontal, layout.margin)
        .contentShape(.rect)
        .highPriorityGesture(drag)
    }

    private var emptyMessage: some View {
        ScrollView {
            Text("No videos in this playlist yet. Add some from the profile button at the top of the player.")
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, layout.margin)
                .padding(.top, 8)
        }
    }

    private var videoList: some View {
        ScrollViewReader { proxy in
            Group {
                if isVertical {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) { cards }
                            .padding(.horizontal, layout.margin)
                            .padding(.top, 4)
                            .padding(.bottom, layout.insets.bottom + 12)
                    }
                } else {
                    ScrollView(.horizontal) {
                        LazyHStack(alignment: .top, spacing: 14) { cards }
                            .padding(.horizontal, layout.margin)
                            .padding(.top, 4)
                    }
                    .scrollIndicators(.hidden)
                }
            }
            .onChange(of: isShowing) { if isShowing { showCurrent(with: proxy) } }
            .onChange(of: isVertical) { showCurrent(with: proxy) }
        }
    }

    private var cards: some View {
        ForEach(app.library.playlist) { video in
            VideoCard(video: video, isCurrent: video.id == currentID, isVertical: isVertical) { choose(video) }
        }
    }

    private func showCurrent(with proxy: ScrollViewProxy) {
        guard let currentID else { return }

        proxy.scrollTo(currentID, anchor: typeSize.isAccessibilitySize ? .top : .center)
    }

    private func choose(_ video: Video) {
        switch app.choice(for: video) {
        case .play:
            app.playback.load(video)
            close()
        case .alreadyDownloading:
            break
        case .needsServer:
            notice = .serverNeeded(video)
        case let .download(server):
            Task { await download(video, from: server) }
        }
    }

    private func report(_ notice: Notice) {
        guard isOpen else { return announce(notice.title) }

        self.notice = notice
    }

    private func download(_ video: Video, from server: ServerAddress) async {
        announce(String(localized: "Downloading \(video.title)"))

        do {
            try await app.library.download(video.id, from: server)
        } catch {
            report(.downloadFailed(video))
        }
    }
}

#if DEBUG
#Preview("Playlist") {
    @Previewable @State var isOpen = true

    PreviewApp(.downloaded) { _ in
        PreviewLayout { layout in
            ShelfView(
                layout: layout,
                isOpen: $isOpen,
                isShowing: true,
                drag: DragGesture(),
                close: {},
                openServer: {}
            )
            .frame(height: layout.shelfHeight)
        }
    }
}

#Preview("Playlist, landscape", traits: .landscapeLeft) {
    @Previewable @State var isOpen = true

    PreviewApp(.downloaded) { _ in
        PreviewLayout { layout in
            ShelfView(
                layout: layout,
                isOpen: $isOpen,
                isShowing: true,
                drag: DragGesture(),
                close: {},
                openServer: {}
            )
            .frame(height: layout.shelfHeight)
        }
    }
}

#Preview("Nothing downloaded") {
    @Previewable @State var isOpen = true

    PreviewApp(.noneDownloaded) { _ in
        PreviewLayout { layout in
            ShelfView(
                layout: layout,
                isOpen: $isOpen,
                isShowing: true,
                drag: DragGesture(),
                close: {},
                openServer: {}
            )
            .frame(height: layout.shelfHeight)
        }
    }
}

#Preview("Empty playlist") {
    @Previewable @State var isOpen = true

    PreviewApp(.emptyPlaylist) { _ in
        PreviewLayout { layout in
            ShelfView(
                layout: layout,
                isOpen: $isOpen,
                isShowing: true,
                drag: DragGesture(),
                close: {},
                openServer: {}
            )
            .frame(height: layout.shelfHeight)
        }
    }
}

#Preview("Downloading") {
    @Previewable @State var isOpen = true

    PreviewApp(.downloaded, prepare: { $0.showSync() }) { _ in
        PreviewLayout { layout in
            ShelfView(
                layout: layout,
                isOpen: $isOpen,
                isShowing: true,
                drag: DragGesture(),
                close: {},
                openServer: {}
            )
            .frame(height: layout.shelfHeight)
        }
    }
}
#endif
