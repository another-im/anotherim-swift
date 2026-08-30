import SwiftUI

struct ChatListRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @ObservedObject var avatars: AvatarService

    let owner: BareJID
    let chatSummary: ChatSummarySnapshot
    let displayName: String
    let onBlock: (() -> Void)?

    var body: some View {
        HStack(spacing: UIConstants.Spacing.default) {
            SharedAvatarView(
                iconType: iconType,
                iconSize: .medium
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(displayName)
                        .foregroundStyle(Color.Material.Text.main)
                        .font(.title2semibold)
                        .lineLimit(1)

                    Spacer()

                    deliveryStatus

                    if let date = chatSummary.date {
                        Text(date.chatListDateString())
                            .font(.body4)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }

                HStack(spacing: 6) {
                    encryptionStatusView

                    Text(previewText)
                        .foregroundStyle(Color.Material.Text.sub)
                        .font(.body2)
                        .lineLimit(1)

                    Spacer()

                    if chatSummary.unreadCount > 0 {
                        SharedUnreadBadge(count: chatSummary.unreadCount)
                    }
                }
            }
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Spacing.default)
        .background(Color.Material.Background.light)
        .contentShape(Rectangle())
        .onTapGesture(perform: openChat)
        .task {
            await avatars.request(chatSummary.peerJID, account: owner)
        }
        .contextMenu {
            Button(L10n.ChatsList.Actions.sendMessage, systemImage: "message", action: openChat)
            if let onBlock {
                Button(
                    String(localized: "ChatsList.actions.block"),
                    systemImage: "hand.raised.fill",
                    role: .destructive,
                    action: onBlock
                )
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(Color.Material.Background.dark)
        }
    }

    @ViewBuilder private var deliveryStatus: some View {
        if chatSummary.direction == .outbound {
            SharedMessageDeliveryIndicator(
                delivery: chatSummary.delivery,
                displayed: chatSummary.displayed
            )
        }
    }

    private var encryptionStatusView: some View {
        Image(systemName: encryptionStatus.icon)
            .font(.body4)
            .foregroundStyle(encryptionStatus.color)
            .accessibilityLabel(encryptionStatus.label)
    }

    private var iconType: SharedListRowIconType {
        avatars.iconType(for: chatSummary.peerJID, account: owner)
    }

    private func openChat() {
        router.showScreen(.push) { _ in
            ChatScreen(viewModel: .init(
                appEnv: env,
                owner: owner,
                chat: chatSummary,
                displayName: displayName
            ))
        }
    }

    private var previewText: String {
        if let preview = chatSummary.preview, !preview.isEmpty {
            guard chatSummary.previewTruncated, !preview.hasSuffix("…") else {
                return preview
            }
            return preview + "…"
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

    private var encryptionStatus: MessageStatus {
        switch chatSummary.encryption {
        case .none:
            return MessageStatus(
                icon: "lock.open",
                label: L10n.ChatsList.Status.Encryption.plaintext,
                color: Color.Material.Elements.inactive
            )

        case .omemo1, .omemo2, .decrypted:
            return MessageStatus(
                icon: "lock.fill",
                label: L10n.ChatsList.Status.Encryption.encrypted,
                color: Color.Material.Elements.active
            )

        case .notForThisDevice:
            return MessageStatus(
                icon: "lock.slash",
                label: L10n.ChatsList.Status.Encryption.notForThisDevice,
                color: Color.orange
            )

        case .failed:
            return MessageStatus(
                icon: "exclamationmark.shield.fill",
                label: L10n.ChatsList.Status.Encryption.failed,
                color: Color.red
            )
        }
    }
}

private struct MessageStatus {
    let icon: String
    let label: String
    let color: Color
}
