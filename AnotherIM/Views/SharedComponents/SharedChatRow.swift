import SwiftUI

struct SharedChatRow: View {
    let iconType: SharedListRowIconType
    let senderName: String
    let lastMessageText: String
    let lastMessageDateString: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: UIConstants.defaultSpacing) {
                // Icon
                SharedAvatarView(
                    iconType: iconType,
                    iconSize: .medium
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(senderName)
                        .foregroundStyle(Color.Material.Text.main)
                        .font(.title2semibold)
                        .lineLimit(1)

                    // Text
                    Text(lastMessageText)
                        .foregroundStyle(Color.Material.Text.sub)
                        .font(.body2)
                        .lineLimit(1)
                }

                Spacer()

                VStack {
                    Text(lastMessageDateString)
                        .font(.sub1)
                        .foregroundStyle(Color.Material.Text.sub)

                    Spacer()
                }
            }
            .padding(.horizontal, UIConstants.defaultPadding)
            .padding(.vertical, UIConstants.defaultSpacing)

            Rectangle()
                .frame(maxWidth: .infinity)
                .frame(height: 1)
                .foregroundStyle(Color.Material.Background.dark)
        }
        .listRowInsets(.zero)
        .listRowSeparator(.hidden)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.Material.Background.light)
    }
}
