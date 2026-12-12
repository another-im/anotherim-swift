import SwiftUI

/// A round button of a call with its word under it: the glyph on a wash, the word in `caption`, the side growing
/// with the text. Its colours are the screen's (on the peer's or the group's colour, selected, red to leave).
struct KitRoundButton: View {
    let systemImage: String
    let title: String
    let fill: Color
    let ink: Color
    var caption: Color = SharedStyle.Colors.Text.main
    var isSelected = false
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 58

    var body: some View {
        Button(action: action) {
            VStack(spacing: SharedStyle.Space.x6) {
                Image(systemName: systemImage)
                    .font(SharedStyle.Fonts.title2.weight(.semibold))
                    .frame(width: side, height: side)
                    .background(fill, in: Circle())
                    .foregroundStyle(ink)
                Text(title)
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(caption)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: side + SharedStyle.Space.x16)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
