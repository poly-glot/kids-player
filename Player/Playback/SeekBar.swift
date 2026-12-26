import SwiftUI

struct SeekBar: View {
    private static let secondsBetweenSeeks = 0.3
    private static let accessibilityStep = 10.0
    private static let endMargin = 0.5

    @Environment(AppModel.self) private var app

    @Binding var isScrubbing: Bool

    @State private var scrubPosition: Double?
    @State private var lastSeek = Date.distantPast

    private var playback: PlaybackController { app.playback }
    private var upperBound: Double { max(playback.duration, 1) }
    private var position: Double { min(max(scrubPosition ?? playback.position, 0), upperBound) }

    var body: some View {
        HStack(spacing: 12) {
            Text(PlaybackText.clock(position))
                .accessibilityHidden(true)

            Slider(value: Binding(get: { position }, set: scrub), in: 0...upperBound, onEditingChanged: scrubbingChanged)
                .frame(minHeight: 44)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Position")
                .accessibilityValue(PlaybackText.spokenProgress(position, of: playback.duration))
                .accessibilityAdjustableAction(adjust)

            Text(PlaybackText.clock(playback.duration))
                .accessibilityHidden(true)
        }
        .font(.footnote.monospacedDigit())
        .foregroundStyle(.white)
        .lineLimit(1)
        .onChange(of: playback.currentVideo?.id) { scrubPosition = nil }
        .onDisappear { isScrubbing = false }
    }

    private func scrub(to position: Double) {
        guard isScrubbing else { return playback.seek(to: position) }

        scrubPosition = position
        guard Date.now.timeIntervalSince(lastSeek) >= Self.secondsBetweenSeeks else { return }

        lastSeek = .now
        playback.seek(to: min(position, upperBound - Self.endMargin))
    }

    private func scrubbingChanged(_ isEditing: Bool) {
        isScrubbing = isEditing
        guard !isEditing, let target = scrubPosition else { return }

        playback.seek(to: target)
        scrubPosition = nil
    }

    private func adjust(_ direction: AccessibilityAdjustmentDirection) {
        switch direction {
        case .increment: playback.skip(by: Self.accessibilityStep)
        case .decrement: playback.skip(by: -Self.accessibilityStep)
        @unknown default: break
        }
    }
}

#if DEBUG
#Preview("At the start", traits: .sizeThatFitsLayout) {
    @Previewable @State var isScrubbing = false

    PreviewApp(.downloaded) { _ in
        SeekBar(isScrubbing: $isScrubbing)
            .padding()
            .background(.black)
    }
}

#Preview("Half way", traits: .sizeThatFitsLayout) {
    @Previewable @State var isScrubbing = false

    PreviewApp(.downloaded, prepare: { $0.seekHalfway() }) { _ in
        SeekBar(isScrubbing: $isScrubbing)
            .padding()
            .background(.black)
    }
}
#endif
