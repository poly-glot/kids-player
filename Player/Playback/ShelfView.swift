import SwiftUI

struct ShelfView: View {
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

    let layout: PlayerLayout
    let onInteraction: () -> Void
    let openServer: () -> Void

    @State private var notice: Notice?

    private var currentID: String? { app.playback.currentVideo?.id }

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if layout.isPortrait {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 12) { cards }
                            .padding(.horizontal, layout.margin)
                            .padding(.top, 8)
                            .padding(.bottom, layout.insets.bottom + 12)
                    }
                } else {
                    ScrollView(.horizontal) {
                        HStack(alignment: .top, spacing: 14) { cards }
                            .padding(.horizontal, layout.margin)
                            .padding(.top, 8)
                    }
                    .scrollIndicators(.hidden)
                    .padding(.bottom, max(layout.insets.bottom, 8))
                }
            }
            .onAppear { showCurrent(with: proxy) }
            .onChange(of: currentID) { showCurrent(with: proxy) }
            .onChange(of: layout.isPortrait) { showCurrent(with: proxy) }
        }
        .foregroundStyle(.white)
        .simultaneousGesture(DragGesture().onChanged { _ in onInteraction() })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(PlaybackText.playlistTitle(app.library.activeProfile))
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

    private var cards: some View {
        ForEach(app.library.playlist) { video in
            VideoCard(video: video, isCurrent: video.id == currentID, isVertical: layout.isPortrait) { choose(video) }
        }
    }

    private func showCurrent(with proxy: ScrollViewProxy) {
        guard let currentID else { return }

        proxy.scrollTo(currentID, anchor: typeSize.isAccessibilitySize ? .top : .center)
    }

    private func choose(_ video: Video) {
        onInteraction()

        switch app.choice(for: video) {
        case .play: app.playback.load(video)
        case .alreadyDownloading: break
        case .needsServer: notice = .serverNeeded(video)
        case let .download(server): Task { await download(video, from: server) }
        }
    }

    private func download(_ video: Video, from server: ServerAddress) async {
        announce(String(localized: "Downloading \(video.title)"))

        do {
            try await app.library.download(video.id, from: server)
        } catch {
            notice = .downloadFailed(video)
        }
    }
}

#if DEBUG
private struct ShelfPreview: View {
    var library = PreviewLibrary.downloaded
    var prepare: (AppModel) -> Void = { _ in }

    var body: some View {
        PreviewApp(library, prepare: prepare) { _ in
            PreviewLayout { layout in
                ShelfView(layout: layout, onInteraction: {}, openServer: {})
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
    }
}

#Preview("Playlist") { ShelfPreview() }

#Preview("Playlist, landscape", traits: .landscapeLeft) { ShelfPreview() }

#Preview("Nothing downloaded") { ShelfPreview(library: .noneDownloaded) }

#Preview("Downloading") { ShelfPreview(prepare: { $0.showSync() }) }
#endif
