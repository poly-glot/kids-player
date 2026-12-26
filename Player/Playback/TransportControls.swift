import SwiftUI

struct TransportControls: View {
    private static let skipSeconds = 10.0

    @Environment(AppModel.self) private var app

    let isPortrait: Bool
    let onInteraction: () -> Void

    private var playback: PlaybackController { app.playback }

    var body: some View {
        HStack(spacing: isPortrait ? 12 : 26) {
            neighbourButton(String(localized: "Previous video"), symbol: "backward.end.fill", video: playback.previousVideo, action: playback.previous)

            iconButton(String(localized: "Back 10 seconds"), symbol: "gobackward.10") { playback.skip(by: -Self.skipSeconds) }
                .accessibilityInputLabels(["Back 10 seconds", "Back"])

            iconButton(
                playback.isPlaying ? String(localized: "Pause") : String(localized: "Play"),
                symbol: playback.isPlaying ? "pause.fill" : "play.fill",
                diameter: 72,
                action: playback.toggle
            )

            iconButton(String(localized: "Forward 10 seconds"), symbol: "goforward.10") { playback.skip(by: Self.skipSeconds) }
                .accessibilityInputLabels(["Forward 10 seconds", "Forward"])

            neighbourButton(String(localized: "Next video"), symbol: "forward.end.fill", video: playback.nextVideo, action: playback.next)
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
        Button {
            onInteraction()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: diameter * 0.44, weight: .semibold))
        }
        .buttonStyle(OverlayButtonStyle(diameter: diameter))
        .accessibilityLabel(label)
    }
}

#if DEBUG
#Preview("Paused", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded) { _ in
        TransportControls(isPortrait: true, onInteraction: {})
            .padding()
            .background(.black)
    }
}

#Preview("Playing", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded, prepare: { $0.playback.play() }) { _ in
        TransportControls(isPortrait: true, onInteraction: {})
            .padding()
            .background(.black)
    }
}

#Preview("No video", traits: .sizeThatFitsLayout) {
    PreviewApp(.empty) { _ in
        TransportControls(isPortrait: true, onInteraction: {})
            .padding()
            .background(.black)
    }
}

#Preview("Landscape spacing", traits: .landscapeLeft) {
    PreviewApp(.downloaded) { _ in
        TransportControls(isPortrait: false, onInteraction: {})
            .padding()
            .background(.black)
    }
}
#endif
