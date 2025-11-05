import SwiftUI

struct ConversationSectionHeaderView: View {
    let date: Date

    var body: some View {
        HStack {
            Spacer()

            Text(date.chatDateString())
                .font(.body3semibold)
                .foregroundStyle(Color.Material.Text.primaryButton)
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .environment(\.colorScheme, .dark)
                }

            Spacer()
        }
        .padding(.vertical, 8)
    }
}
