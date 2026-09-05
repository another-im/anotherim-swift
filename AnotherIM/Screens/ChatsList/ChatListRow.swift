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
        HStack(spacing: SharedStyle.Spacing.default) {
            SharedAvatarView(
                iconType: iconType,
                iconSize: .medium,
                letterSource: chatSummary.peerJID == owner ? nil : displayName
            )

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(displayName)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .font(SharedStyle.Fonts.title2semibold)
                        .lineLimit(1)

                    Spacer()

                    deliveryStatus

                    if let date = chatSummary.date {
                        Text(date.chatListDateString())
                            .font(SharedStyle.Fonts.body4)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }

                HStack(spacing: 6) {
                    encryptionStatusView

                    Text(previewText)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .font(SharedStyle.Fonts.body2)
                        .lineLimit(1)

                    Spacer()

                    if chatSummary.unreadCount > 0 {
                        SharedUnreadBadge(count: chatSummary.unreadCount)
                    }
                }
            }
        }
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Spacing.default)
        .background(SharedStyle.Colors.Background.light)
        .contentShape(Rectangle())
        .onTapGesture(perform: openChat)
        .task {
            await avatars.request(chatSummary.peerJID, account: owner)
        }
        .contextMenu {
            Button(String(localized: .chatsListActionsSendMessage), systemImage: "message", action: openChat)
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
                .foregroundStyle(SharedStyle.Colors.Background.dark)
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
            .font(SharedStyle.Fonts.body4)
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
        if chatSummary.retracted {
            return String(localized: .chatMessageDeleted)
        }

        if let preview = chatSummary.preview, !preview.isEmpty {
            guard chatSummary.previewTruncated, !preview.hasSuffix("…") else {
                return preview
            }
            return preview + "…"
        }

        guard !chatSummary.lastLocalID.isEmpty else {
            return String(localized: .chatsListLastMsgNoMessages)
        }

        switch chatSummary.encryption {
        case .notForThisDevice:
            return String(localized: .chatsListLastMsgNotForThisDevice)

        case .failed:
            return String(localized: .chatsListLastMsgDecryptionFailed)

        case .omemo1, .omemo2:
            return String(localized: .chatsListLastMsgEncrypted)

        case .none, .decrypted:
            return String(localized: .chatsListLastMsgMessage)
        }
    }

    private var encryptionStatus: MessageStatus {
        switch chatSummary.encryption {
        case .none:
            return MessageStatus(
                icon: "lock.open",
                label: String(localized: .chatsListStatusEncryptionPlaintext),
                color: SharedStyle.Colors.Elements.inactive
            )

        case .omemo1, .omemo2, .decrypted:
            return MessageStatus(
                icon: "lock.fill",
                label: String(localized: .chatsListStatusEncryptionEncrypted),
                color: SharedStyle.Colors.Elements.active
            )

        case .notForThisDevice:
            return MessageStatus(
                icon: "lock.slash",
                label: String(localized: .chatsListStatusEncryptionNotForThisDevice),
                color: Color.orange
            )

        case .failed:
            return MessageStatus(
                icon: "exclamationmark.shield.fill",
                label: String(localized: .chatsListStatusEncryptionFailed),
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
