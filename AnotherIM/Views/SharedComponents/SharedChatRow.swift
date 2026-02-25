import SwiftUI

struct SharedChatRow: View {
    let iconType: SharedListRowIconType
    let senderName: String
    let lastMessageText: String
    let lastMessageDateString: String

    @Binding var isPinned: Bool
    @Binding var isMuted: Bool
    @Binding var isUnsecured: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: UIConstants.defaultSpacing) {
                // Icon
                SharedAvatarView(
                    iconType: iconType,
                    iconSize: .medium
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 4) {
                        Text(senderName)
                            .foregroundStyle(Color.Material.Text.main)
                            .lineLimit(1)

                        if isMuted {
                            Image(systemName: "speaker.slash.fill")
                                .foregroundStyle(Color.Material.Elements.inactive)
                        }

                        if isUnsecured {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(Color.Rainbow.red800)
                        }
                    }
                    .font(.title2semibold)

                    // Text
                    Text(lastMessageText)
                        .foregroundStyle(Color.Material.Text.sub)
                        .font(.body2)
                        .lineLimit(1)
                }

                Spacer()

                VStack(alignment: .trailing) {
                    Text(lastMessageDateString)
                        .opacity(0.6)

                    Spacer()

                    if isPinned {
                        Image(systemName: "pin.fill")
                    }
                }
                .font(.body4)
                .foregroundStyle(Color.Material.Text.sub)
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
