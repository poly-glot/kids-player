import AVFoundation
import SwiftUI

struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.isUserInteractionEnabled = false
        view.playerLayer?.videoGravity = .resizeAspect
        view.playerLayer?.player = player

        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        guard view.playerLayer?.player !== player else { return }

        view.playerLayer?.player = player
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }

    var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
}
