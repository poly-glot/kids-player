import SwiftUI

struct TransportControls: View {
    @Environment(AppModel.self) private var app

    let onInteraction: () -> Void

    private var playback: PlaybackController { app.playback }

    var body: some View {
        HStack {
            neighbourButton(String(localized: "Previous video"), symbol: "backward.end.fill", video: playback.previousVideo, action: playback.previous)

            Spacer()

            neighbourButton(String(localized: "Next video"), symbol: "forward.end.fill", video: playback.nextVideo, action: playback.next)
        }
    }

    private func neighbourButton(
        _ name: String,
        symbol: String,
        video: Video?,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            onInteraction()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
        }
        .buttonStyle(OverlayButtonStyle(diameter: 48))
        .accessibilityLabel(video.map { "\(name), \($0.title)" } ?? name)
        .accessibilityInputLabels([name])
        .disabled(video == nil)
    }
}

#if DEBUG
#Preview("Paused", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded) { _ in
        TransportControls(onInteraction: {})
            .padding()
            .background(.black)
    }
}

#Preview("Playing", traits: .sizeThatFitsLayout) {
    PreviewApp(.downloaded, prepare: { $0.playback.play() }) { _ in
        TransportControls(onInteraction: {})
            .padding()
            .background(.black)
    }
}

#Preview("No video", traits: .sizeThatFitsLayout) {
    PreviewApp(.empty) { _ in
        TransportControls(onInteraction: {})
            .padding()
            .background(.black)
    }
}

#Preview("Landscape spacing", traits: .landscapeLeft) {
    PreviewApp(.downloaded) { _ in
        TransportControls(onInteraction: {})
            .padding()
            .background(.black)
    }
}
#endif
