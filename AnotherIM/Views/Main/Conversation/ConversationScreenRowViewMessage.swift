import another_xmpp_swift
import SwiftUI

// MARK: - Row
struct ConversationScreenRowViewMessage: View {
    let message: Message
    let model: ConversationScreenRowViewMessageModel
    let senderDisplayName: String
    let showsSenderName: Bool
    let showsAvatar: Bool
    let reservesAvatarSpace: Bool
    var onRetry: (Message) -> Void = { _ in }
    var onCopy: (Message) -> Void = { _ in }
    var onDelete: (Message) -> Void = { _ in }
    var loadAvatar: (Message) async throws -> UIImage? = { _ in nil }
    var loadAttachment: (Message) async throws -> UIImage? = { _ in nil }

    var body: some View {
        HStack(alignment: .bottom, spacing: UIConstants.smallSpacing) {
            if isOwn { Spacer(minLength: 0) }

            if !isOwn && reservesAvatarSpace {
                ZStack(alignment: .bottomLeading) {
                    if showsAvatar { avatar }
                }
                .frame(width: SharedListRowIconSize.extraSmall.size)
            }

            VStack(alignment: isOwn ? .trailing : .leading, spacing: UIConstants.smallSpacing) {
                VStack(alignment: .leading, spacing: 0) {
                    if showsSenderName && !isOwn {
                        Text(senderDisplayName)
                            .font(.body3)
                            .foregroundStyle(Color.Material.Chat.inboundAttr.opacity(0.7))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.leading, 10)
                            .padding(.top, 4)
                            .padding(.trailing, 4)
                    }
                    content
                        .padding(message.isAttachment ? .init() : .init(
                            top: showsSenderName ? 4 : 8,
                            leading: 10,
                            bottom: 6,
                            trailing: 10
                        ))

                    HStack(spacing: UIConstants.smallSpacing) {
                        Text(ChatDateFormatting.chatBubbleTimeString(for: message.ts))
                            .font(.sub1)
                            .foregroundStyle(metaColor)
                            .opacity(0.7)

                        if lockVisible {
                            Image(systemName: "lock.fill")
                                .font(.sub1)
                                .foregroundStyle(metaColor)
                        }

                        if isOwn { status }
                    }
                    .padding(message.isAttachment ? .init(top: 0, leading: 4, bottom: 4, trailing: 4) : .init(top: 0, leading: 10, bottom: 8, trailing: 10))
                    .if(message.isAttachment) { view in
                        view
                            .background {
                                if message.isAttachment { Capsule().fill(.regularMaterial) }
                            }
                    }
                }
                .layoutPriority(1)
                .background(
                    isOwn
                        ? AnyShapeStyle(
                            LinearGradient(
                                colors: [
                                    Color.Material.Chat.outboundStartGradient,
                                    Color.Material.Chat.outboundEndGradient
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        : AnyShapeStyle(Color.Material.Chat.inbound)
                )
                .clipShape(ConversationMessageBubble(isOwn: isOwn))
                .contentShape(ConversationMessageBubble(isOwn: isOwn))
                .contextMenu { menu }
                .frame(maxWidth: maxWidth, alignment: isOwn ? .trailing : .leading)
                .fixedSize(horizontal: false, vertical: true)
            }

            if !isOwn { Spacer(minLength: 0) }
        }
        .padding(.horizontal, UIConstants.smallPadding)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: isOwn ? .trailing : .leading)
        .task(id: message.anchor) {
            model.bind(message.anchor)
            if showsAvatar {
                model.loadAvatar { try await loadAvatar(message) }
            }
            if message.isAttachment {
                model.loadAttachment { try await loadAttachment(message) }
            }
        }
    }

    @ViewBuilder
    private var avatar: some View {
        switch model.avatarPhase {
        case let .ready(image):
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: SharedListRowIconSize.extraSmall.size, height: SharedListRowIconSize.extraSmall.size)
                .clipShape(Circle())

        default:
            SharedAvatarView(iconType: .charCircle(senderDisplayName), iconSize: .extraSmall)
        }
    }

    @ViewBuilder
    private var content: some View {
        if message.isAttachment {
            switch model.attachmentPhase {
            case let .ready(image):
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 180, height: 140)
                    .clipped()

            case .loading:
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.Material.Chat.inbound)
                    ProgressView()
                }
                .frame(width: 180, height: 140)

            default:
                HStack(spacing: 8) {
                    Image(systemName: "paperclip")
                    Text("Attachment").lineLimit(1)
                }
                .font(.body2)
                .foregroundStyle(Color.Material.Text.main)
                .padding(12)
            }
        } else if message.encryption == .omemoNotForThisDevice {
            Label(message.body ?? "...", systemImage: "iphone.slash")
                .font(.body2)
                .foregroundStyle(Color.Material.Chat.systemText)
                .multilineTextAlignment(.leading)
        } else {
            Text(message.body ?? "...")
                .font(.body2)
                .foregroundStyle(Color.Material.Text.main)
                .multilineTextAlignment(.leading)
        }
    }

    @ViewBuilder
    private var status: some View {
        switch message.status {
        case .pending:
            ProgressView().controlSize(.small)

        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.sub1)
                .foregroundStyle(Color.Rainbow.red800)

        case .sent:
            Image(systemName: "paperplane.fill")
                .font(.sub1)
                .foregroundStyle(metaColor)

        case .delivered:
            Image(systemName: "checkmark")
                .font(.sub1)
                .foregroundStyle(metaColor)
        }
    }

    @ViewBuilder
    private var menu: some View {
        if message.status == .failed {
            Button(L10n.Chat.Message.Actions.retry, systemImage: "paperplane.fill") {
                onRetry(message)
            }
        } else {
            Button(L10n.Chat.Message.Actions.copy, systemImage: "document.on.document") {
                onCopy(message)
            }
            Button(L10n.Chat.Message.Actions.delete, systemImage: "trash", role: .destructive) {
                onDelete(message)
            }
        }
    }

    private var lockVisible: Bool {
        switch message.encryption {
        case .omemoEncrypted, .omemoDecrypted, .omemoNotForThisDevice:
            true

        default:
            false
        }
    }
}

private struct ConversationMessageBubble: Shape {
    let isOwn: Bool

    func path(in rect: CGRect) -> Path {
        Path(
            UIBezierPath(
                roundedRect: rect,
                byRoundingCorners: isOwn
                    ? [.topLeft, .topRight, .bottomLeft]
                    : [.topLeft, .topRight, .bottomRight],
                cornerRadii: .init(
                    width: UIConstants.defaultCornerRadius,
                    height: UIConstants.defaultCornerRadius
                )
            ).cgPath
        )
    }
}

private extension ConversationScreenRowViewMessage {
    var isOwn: Bool {
        message.direction == .outbound
    }

    var maxWidth: CGFloat {
        UIScreen.main.bounds.width * 0.75
    }

    var metaColor: Color {
        isOwn ? .Material.Chat.outboundAttr : .Material.Chat.inboundAttr
    }
}
