import SwiftUI

extension Color {
    static let onAccent = Color(red: 0.11, green: 0.04, blue: 0.02)
    static let shelf = Color(red: 0.086, green: 0.078, blue: 0.086)
}

struct OverlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    var diameter: CGFloat = 44

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(minWidth: diameter, minHeight: diameter)
            .background(.black.opacity(0.5), in: .capsule)
            .overlay { Capsule().strokeBorder(.white.opacity(0.2)) }
            .contentShape(.capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
    }
}

struct DoubleTapOverlayButtonStyle: PrimitiveButtonStyle {
    let onSingleTap: () -> Void

    func makeBody(configuration: Configuration) -> some View {
        Button(action: onSingleTap) {
            configuration.label
        }
        .buttonStyle(OverlayButtonStyle())
        .simultaneousGesture(TapGesture(count: 2).onEnded { configuration.trigger() })
    }
}

struct PlainOverlayButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}
