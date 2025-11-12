import SwiftUI

struct ConversationSectionHeaderView: View {
    enum Size {
        static let height: CGFloat = 25
        static let padding: CGFloat = 12
    }

    let date: Date

    var body: some View {
        HStack {
            Spacer()

            Text(date.chatDateString())
                .font(.body3semibold)
                .foregroundStyle(Color.Material.Text.main)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                }

            Spacer()
        }
        .frame(height: Size.height)
        .padding(.vertical, Size.padding)
    }
}
