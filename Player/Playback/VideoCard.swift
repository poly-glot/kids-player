import SwiftUI

struct VideoCard: View {
    private static let cardWidth: CGFloat = 176
    private static let rowThumbnailWidth: CGFloat = 128

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    let video: Video
    let isCurrent: Bool
    let isVertical: Bool
    let action: () -> Void

    private var isDownloaded: Bool { app.library.isDownloaded(video.id) }
    private var isRow: Bool { isVertical && !typeSize.isAccessibilitySize }

    private var status: String {
        PlaybackText.status(
            of: video,
            isCurrent: isCurrent,
            isDownloaded: isDownloaded,
            progress: app.library.downloadProgress[video.id]
        )
    }

    var body: some View {
        let layout =
            isRow
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))

        Button(action: action) {
            layout {
                VideoThumbnail(video: video, isDownloaded: isDownloaded, isCurrent: isCurrent)
                    .frame(width: isRow ? Self.rowThumbnailWidth : Self.cardWidth)

                details
            }
            .frame(width: isVertical ? nil : Self.cardWidth, alignment: .leading)
            .frame(maxWidth: isVertical ? .infinity : nil, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(video.title), \(PlaybackText.spoken(video.duration))")
        .accessibilityValue(status)
        .accessibilityHint(isDownloaded ? "Plays this video" : "Downloads this video")
        .accessibilityInputLabels([video.title])
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(.default, action)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(video.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? nil : 2)

            Text(status)
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.white.opacity(0.75))
        }
        .multilineTextAlignment(.leading)
    }
}

private struct VideoThumbnail: View {
    @Environment(AppModel.self) private var app

    let video: Video
    let isDownloaded: Bool
    let isCurrent: Bool

    @State private var image: UIImage?

    var body: some View {
        Color.white.opacity(0.12)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { picture }
            .overlay(alignment: .bottomTrailing) { durationBadge }
            .clipShape(.rect(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(.tint, lineWidth: isCurrent ? 3 : 0)
            }
            .task(id: isDownloaded) { image = await app.thumbnails.image(for: video, at: app.library.localURL(for: video)) }
    }

    @ViewBuilder private var picture: some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: isDownloaded ? "film" : "arrow.down.circle")
                .font(.title2)
                .foregroundStyle(.white.opacity(0.75))
        }
    }

    private var durationBadge: some View {
        Text(PlaybackText.clock(video.duration))
            .font(.caption.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(.black.opacity(0.8), in: .rect(cornerRadius: 4))
            .padding(6)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }
}

#if DEBUG
#Preview("Current", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded) { app in
        if app.library.playlist.indices.contains(0) {
            VideoCard(video: app.library.playlist[0], isCurrent: true, isVertical: true) {}
                .padding()
                .foregroundStyle(.white)
                .background(Color.shelf)
        }
    }
}

#Preview("Downloaded", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded) { app in
        if app.library.playlist.indices.contains(1) {
            VideoCard(video: app.library.playlist[1], isCurrent: false, isVertical: true) {}
                .padding()
                .foregroundStyle(.white)
                .background(Color.shelf)
        }
    }
}

#Preview("Not downloaded", traits: .sizeThatFitsLayout) {
    PreviewApp(.noneDownloaded) { app in
        if app.library.playlist.indices.contains(0) {
            VideoCard(video: app.library.playlist[0], isCurrent: false, isVertical: true) {}
                .padding()
                .foregroundStyle(.white)
                .background(Color.shelf)
        }
    }
}

#Preview("Current, column", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded) { app in
        if app.library.playlist.indices.contains(0) {
            VideoCard(video: app.library.playlist[0], isCurrent: true, isVertical: false) {}
                .padding()
                .foregroundStyle(.white)
                .background(Color.shelf)
        }
    }
}

#Preview("Long title, not downloaded, column", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded) { app in
        if app.library.playlist.indices.contains(2) {
            VideoCard(video: app.library.playlist[2], isCurrent: false, isVertical: false) {}
                .padding()
                .foregroundStyle(.white)
                .background(Color.shelf)
        }
    }
}

#Preview("Downloading", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded, prepare: { $0.showSync() }) { app in
        if app.library.playlist.indices.contains(2) {
            VideoCard(video: app.library.playlist[2], isCurrent: false, isVertical: true) {}
                .padding()
                .foregroundStyle(.white)
                .background(Color.shelf)
        }
    }
}
#endif
