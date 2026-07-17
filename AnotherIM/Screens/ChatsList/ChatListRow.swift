import SwiftUI
import UIKit

struct ChatListRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router

    let owner: BareJID
    let chatSummary: ChatSummarySnapshot
    let avatar: AvatarSnapshot?

    var body: some View {
        HStack(spacing: UIConstants.Spacing.default) {
            SharedAvatarView(
                iconType: iconType,
                iconSize: .medium
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(chatSummary.title)
                        .foregroundStyle(Color.Material.Text.main)
                        .font(.title2semibold)
                        .lineLimit(1)

                    Spacer()

                    if let date = chatSummary.date {
                        Text(date.chatListDateString())
                            .font(.body4)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }

                HStack {
                    Text(previewText)
                        .foregroundStyle(Color.Material.Text.sub)
                        .font(.body2)
                        .lineLimit(1)

                    Spacer()

                    if chatSummary.unreadCount > 0 {
                        Text(String(chatSummary.unreadCount))
                            .font(.body4)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.Material.Elements.active, in: Capsule())
                    }
                }
            }
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Spacing.default)
        .background(Color.Material.Background.light)
        .contentShape(Rectangle())
        .onTapGesture(perform: openChat)
        .contextMenu {
            Button(L10n.ChatsList.Actions.sendMessage, systemImage: "message", action: openChat)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(Color.Material.Background.dark)
        }
    }

    private var iconType: SharedListRowIconType {
        guard let avatar, let image = UIImage(data: avatar.data) else {
            return .charCircle(chatSummary.title)
        }
        return .image(Image(uiImage: image), .clear)
    }

    private func openChat() {
        router.showScreen(.push) { _ in
            // ChatScreen(viewModel: .init(
            //     appEnv: env,
            //     owner: owner,
            //     chat: chatSummary
            // ))
        }
    }

    private var previewText: String {
        if let preview = chatSummary.preview, !preview.isEmpty {
            return preview
        }

        guard !chatSummary.lastLocalID.isEmpty else {
            return L10n.ChatsList.LastMsg.noMessages
        }

        switch chatSummary.encryption {
        case .notForThisDevice:
            return L10n.ChatsList.LastMsg.notForThisDevice

        case .failed:
            return L10n.ChatsList.LastMsg.decryptionFailed

        case .omemo1, .omemo2:
            return L10n.ChatsList.LastMsg.encrypted

        case .none, .decrypted:
            return L10n.ChatsList.LastMsg.message
        }
    }
}
