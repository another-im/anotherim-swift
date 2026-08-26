import SwiftUI
import UIKit

struct ChatListRow: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router

    let owner: BareJID
    let chatSummary: ChatSummarySnapshot
    let displayName: String
    let avatar: AvatarSnapshot?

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

                    if let date = chatSummary.date {
                        Text(date.chatListDateString())
                            .font(.body4)
                            .foregroundStyle(Color.Material.Text.sub)
                    }
                }

                HStack(spacing: 6) {
                    messageStatus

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
        .contextMenu {
            Button(L10n.ChatsList.Actions.sendMessage, systemImage: "message", action: openChat)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .frame(height: 1)
                .foregroundStyle(Color.Material.Background.dark)
        }
    }

    @ViewBuilder private var messageStatus: some View {
        if let deliveryStatus {
            Image(systemName: deliveryStatus.icon)
                .font(.body4)
                .foregroundStyle(deliveryStatus.color)
                .accessibilityLabel(deliveryStatus.label)
        }

        Image(systemName: encryptionStatus.icon)
            .font(.body4)
            .foregroundStyle(encryptionStatus.color)
            .accessibilityLabel(encryptionStatus.label)
    }

    private var iconType: SharedListRowIconType {
        guard let avatar, let image = UIImage(data: avatar.data) else {
            return .charCircle(chatSummary.peerJID.rawValue)
        }
        return .image(Image(uiImage: image), .clear)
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

    private var deliveryStatus: MessageStatus? {
        guard chatSummary.direction == .outbound else { return nil }

        switch chatSummary.delivery {
        case .pending:
            return MessageStatus(
                icon: "clock",
                label: L10n.ChatsList.Status.Delivery.pending,
                color: Color.Material.Elements.inactive
            )

        case .sent:
            return MessageStatus(
                icon: "checkmark",
                label: L10n.ChatsList.Status.Delivery.sent,
                color: Color.Material.Text.sub
            )

        case .delivered:
            return MessageStatus(
                icon: "checkmark.circle",
                label: L10n.ChatsList.Status.Delivery.delivered,
                color: Color.Material.Text.sub
            )

        case .archived:
            return MessageStatus(
                icon: "checkmark.circle.fill",
                label: L10n.ChatsList.Status.Delivery.archived,
                color: Color.Material.Text.sub
            )

        case .failed:
            return MessageStatus(
                icon: "exclamationmark.circle.fill",
                label: L10n.ChatsList.Status.Delivery.failed,
                color: Color.red
            )

        case .received:
            return nil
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
