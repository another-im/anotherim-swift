import another_xmpp_swift
import SwiftUI

protocol MessageRow: View {
    var message: Message { get }
}

struct ConversationMessageRow: View, MessageRow {
    @Environment(\.router) var router

    let message: Message
    let bubblePosition: MessageBubblePosition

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
                    .background(bubbleBackground)
                    .clipShape(ConversationMessageBubble(direction: message.direction, position: bubblePosition))
                    .contentShape(ContentShapeKinds.contextMenuPreview, ConversationMessageBubble(direction: message.direction, position: bubblePosition))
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

    private var bubbleBackground: AnyShapeStyle {
        switch message.direction {
        case .inbound:
            AnyShapeStyle(
                Color.Material.Chat.inbound
            )

        case .outbound:
            AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.Material.Chat.outboundStartGradient,
                        Color.Material.Chat.outboundEndGradient
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
        }
    }
}

struct ConversationMessageBubble: Shape {
    let direction: Message.Direction
    let position: MessageBubblePosition

    func path(in rect: CGRect) -> Path {
        let map: [Message.Direction: [MessageBubblePosition: UIRectCorner]] = [
            .outbound: [
                .single:
                    [.topLeft, .topRight, .bottomLeft],
                .firstInGroup:
                    [.topLeft, .topRight, .bottomLeft],
                .middleInGroup:
                    [.topLeft, .topRight, .bottomLeft],
                .lastInGroup:
                    [.topLeft, .bottomLeft, .bottomRight]
            ],
            .inbound: [
                .single:
                    [.topLeft, .topRight, .bottomRight],
                .firstInGroup:
                    [.topLeft, .topRight, .bottomRight],
                .middleInGroup:
                    [.topLeft, .topRight, .bottomRight],
                .lastInGroup:
                    [.topRight, .bottomRight, .bottomLeft]
            ]
        ]

        let corners = map[direction]?[position] ?? .allCorners

        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(
                width: UIConstants.defaultCornerRadius,
                height: UIConstants.defaultCornerRadius
            )
        )
        return Path(path.cgPath)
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
