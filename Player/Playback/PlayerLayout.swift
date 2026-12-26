import SwiftUI

nonisolated struct PlayerLayout: Equatable {
    static let space = "player"

    let insets: EdgeInsets
    let size: CGSize

    init(safeSize: CGSize, insets: EdgeInsets) {
        self.insets = insets
        size = CGSize(
            width: safeSize.width + insets.leading + insets.trailing,
            height: safeSize.height + insets.top + insets.bottom
        )
    }

    var isPortrait: Bool { size.height > size.width }
    var margin: CGFloat { max(insets.leading, insets.trailing, 18) }
    var portraitVideoHeight: CGFloat { size.width * 9 / 16 }
    var portraitVideoTop: CGFloat { size.height * 0.27 }
    var shelfHeight: CGFloat { size.height * (isPortrait ? 0.7 : 0.68) }

    func videoFrame(stage: CGRect) -> CGRect {
        isPortrait ? stage : CGRect(origin: .zero, size: size)
    }
}
