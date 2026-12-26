import SwiftUI

struct DetailRow: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading) {
            Text(title)
                .foregroundStyle(Color.primary)

            Text(detail)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
    }
}

#if DEBUG
#Preview("Video", traits: .sizeThatFitsLayout) {
    DetailRow(title: "The Little Red Tractor", detail: "5:12")
        .padding()
        .preferredColorScheme(.dark)
}

#Preview("Long title, not downloaded", traits: .sizeThatFitsLayout) {
    DetailRow(title: "A Very Long Bedtime Story About a Bear Who Would Not Go to Sleep", detail: "1:08:45, Not downloaded")
        .padding()
        .preferredColorScheme(.dark)
}
#endif
