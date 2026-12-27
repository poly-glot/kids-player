import SwiftUI

struct VideoCard: View {
    private static let cardWidth: CGFloat = 144
    private static let rowThumbnailWidth: CGFloat = 128
    private static let stripThumbnailWidth: CGFloat = 180

    @Environment(AppModel.self) private var app
    @Environment(\.dynamicTypeSize) private var typeSize

    let video: Video
    let isCurrent: Bool
    let isVertical: Bool
    let action: () -> Void

    private var isDownloaded: Bool { app.library.isDownloaded(video.id) }
    private var isRow: Bool { isVertical && !typeSize.isAccessibilitySize }
    private var progress: Double? { app.library.downloadProgress[video.id] }

    private var status: String {
        PlaybackText.status(of: video, isCurrent: isCurrent, isDownloaded: isDownloaded, progress: progress)
    }

    private var thumbnailWidth: CGFloat {
        guard isVertical else { return Self.stripThumbnailWidth }

        return isRow ? Self.rowThumbnailWidth : Self.cardWidth
    }

    var body: some View {
        let layout =
            isRow
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 12))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 6))

        Button(action: action) {
            layout {
                VideoThumbnail(video: video, isDownloaded: isDownloaded, isCurrent: isCurrent, progress: isVertical ? nil : progress)
                    .frame(width: thumbnailWidth)

                if isVertical { details }
            }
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
    let progress: Double?

    @State private var image: UIImage?

    var body: some View {
        Color.white.opacity(0.12)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay { picture }
            .overlay(alignment: .bottomTrailing) { durationBadge }
            .overlay(alignment: .bottom) { downloadBar }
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

    @ViewBuilder private var downloadBar: some View {
        if let progress {
            ProgressView(value: progress)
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
private struct CardPreview: View {
    var library = PreviewLibrary.downloaded
    var index = 0
    var isCurrent = false
    var isVertical = true
    var prepare: (AppModel) -> Void = { _ in }

    var body: some View {
        PreviewApp(library, prepare: prepare) { app in
            if app.library.playlist.indices.contains(index) {
                VideoCard(video: app.library.playlist[index], isCurrent: isCurrent, isVertical: isVertical) {}
                    .padding()
                    .foregroundStyle(.white)
                    .background(Color.shelf)
            }
        }
    }
}

#Preview("Current", traits: .sizeThatFitsLayout) { CardPreview(isCurrent: true) }

#Preview("Downloaded", traits: .sizeThatFitsLayout) { CardPreview(index: 1) }

#Preview("Not downloaded", traits: .sizeThatFitsLayout) { CardPreview(library: .noneDownloaded) }

#Preview("Current, column", traits: .sizeThatFitsLayout) { CardPreview(isCurrent: true, isVertical: false) }

#Preview("Downloading", traits: .sizeThatFitsLayout) { CardPreview(index: 2, prepare: { $0.showSync() }) }

#Preview("Downloading, column", traits: .sizeThatFitsLayout) {
    CardPreview(index: 2, isVertical: false, prepare: { $0.showSync() })
}
#endif
