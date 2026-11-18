import SwiftUI

struct ChatScreenRowViewDateSeparator: View {
    enum Size {
        static let height: CGFloat = 25
        static let padding: CGFloat = 12
    }

    let title: String

    init(separator: ChatDaySeparatorItem) {
        title = separator.title
    }

    init(title: String) {
        self.title = title
    }

    var body: some View {
        HStack {
            Spacer()

            Text(title)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .materialBackground(
                    cornerRadius: SharedStyle.CornerRadius.big
                )

            Spacer()
        }
        .frame(height: Size.height)
        .padding(.vertical, Size.padding)
    }
}
