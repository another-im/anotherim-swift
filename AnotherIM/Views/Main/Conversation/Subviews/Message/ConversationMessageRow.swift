import another_xmpp_swift
import SwiftUI

protocol MessageRow: View {
    var message: Message { get }
}

struct ConversationMessageRow: View, MessageRow {
    @Environment(\.router) var router

    let message: Message
    let bubblePosition: MessageBubblePosition

    private var bubble: ConversationMessageBubble {
        ConversationMessageBubble(
            direction: message.direction,
            position: bubblePosition
        )
    }

    init(
        message: Message,
        bubblePosition: MessageBubblePosition = .single
    ) {
        self.message = message
        self.bubblePosition = bubblePosition
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: UIConstants.smallSpacing) {
                if message.direction == .outbound {
                    Spacer()
                }

                groupSenderView()

                HStack(spacing: UIConstants.defaultSpacing) {
                    if message.direction == .outbound {
                        messageStatusView()
                    }

                    ConversationMessageContainer(
                        message: message,
                        bubblePosition: bubblePosition
                    )
                    .background(bubble.background)
                    .clipShape(bubble)
                    .contentShape(ContentShapeKinds.contextMenuPreview, bubble)
                    .contextMenu {
                        messageContextMenu()
                    }
                }

                if message.direction == .inbound {
                    Spacer()
                }
            }
            .padding(.horizontal, UIConstants.smallPadding)
            .padding(.bottom, bubblePosition == .lastInGroup ? 4 : 0)
        }
    }
}

// MARK: - Context Menu

private extension ConversationMessageRow {
    @ViewBuilder
    private func messageContextMenu() -> some View {
        switch message.status {
        case .failed:
            failureContextMenu()

        default:
            defaultContextMenu()
        }
    }

    private func defaultContextMenu() -> some View {
        Button(L10n.Chat.Message.Actions.copy, systemImage: "document.on.document") {
            UIPasteboard.general.string = message.body
            router.showStatusToast(
                .normal(
                    iconName: "document.on.document",
                    title: L10n.Chat.Message.Status.copied
                )
            )
        }
    }

    private func failureContextMenu() -> some View {
        Button(L10n.Chat.Message.Actions.retry, systemImage: "paperplane.fill") {
            // TODO: - message retry
        }
    }
}

// MARK: - Group Sender View

private extension ConversationMessageRow {
    @ViewBuilder
    private func groupSenderView() -> some View {
        if message.direction == .inbound {
            switch bubblePosition {
            case .firstInGroup, .middleInGroup:
                Spacer()
                    .frame(width: SharedListRowIconSize.extraSmall.size)

            case .lastInGroup:
                SharedAvatarView(iconType: .charCircle("T"), iconSize: .extraSmall)

            case .single:
                EmptyView()
            }
        }
    }
}

// MARK: - Status View

private extension ConversationMessageRow {
    @ViewBuilder
    private func messageStatusView() -> some View {
        switch message.status {
        case .pending:
            ProgressView()
                .controlSize(.small)

        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.body1)
                .foregroundStyle(Color.Rainbow.red800)

        default:
            EmptyView()
        }
    }
}
