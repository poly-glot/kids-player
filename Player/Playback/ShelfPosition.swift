import CoreGraphics

enum ShelfPosition {
    private static let openingShare = 0.2
    private static let closingShare = 0.25

    static func offset(isOpen: Bool, dragged distance: CGFloat, height: CGFloat) -> CGFloat {
        let resting = isOpen ? 0 : height

        return min(max(resting + distance, 0), height)
    }

    static func settlesOpen(isOpen: Bool, predicted distance: CGFloat, height: CGFloat) -> Bool {
        isOpen ? distance < height * closingShare : distance < -height * openingShare
    }
}
