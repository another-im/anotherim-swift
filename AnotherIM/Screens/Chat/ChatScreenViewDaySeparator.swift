import SwiftUI

struct ChatScreenRowViewDateSeparator: View {
    enum Size {
        static let height: CGFloat = 25
        static let padding: CGFloat = 12
    }

    let separator: ChatDaySeparatorItem
    /// Centred words in the secondary ink and no pill, as Signal dates its history (ChatPaneStyle.plainSystemRows).
    var plain = false

    var body: some View {
        HStack {
            Spacer()

            if plain {
                Text(separator.title)
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else {
                Text(separator.title)
                    .font(SharedStyle.Fonts.body3semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 8)
                    .materialBackground(
                        cornerRadius: SharedStyle.CornerRadius.big
                    )
            }

            Spacer()
        }
        .frame(height: Size.height)
        .padding(.vertical, plain ? SharedStyle.Platform.web(8) : Size.padding)
    }
}
