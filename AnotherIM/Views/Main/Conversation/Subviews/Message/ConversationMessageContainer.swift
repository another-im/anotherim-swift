import another_xmpp_swift
import PDFKit
import QuickLook
import SwiftUI

struct ConversationMessageContainer: View {
    let message: Message
    let bubblePosition: MessageBubblePosition

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            MessageBodyView(
                message: message,
                bubblePosition: bubblePosition
            )
            .frame(
                minWidth: 50,
                alignment: message.direction == .outbound ? .trailing : .leading
            )
            .padding(.bottom, message.isAttachment ? 0 : 6)

            MessageAttr(
                message: message
            )
            .padding(message.isAttachment ? 4 : 0)
        }
        .padding(.trailing, message.isAttachment ? 0 : 6)
        .padding(.bottom, message.isAttachment ? 0 : 4)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct MessageBodyView: View {
    let message: Message
    let bubblePosition: MessageBubblePosition

    var body: some View {
        if message.isAttachment {
            ConversationAttachmentView(message: message)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if message.direction == .inbound, bubblePosition == .firstInGroup {
                    Text(message.from)
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                }

                if message.encryption == .omemoNotForThisDevice {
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
            .padding([.top, .leading], 8)
            .padding(.bottom, 12)
        }
    }
}

private struct MessageAttr: View {
    let message: Message

    private var attribiteTextColor: Color {
        switch message.direction {
        case .outbound:
            Color.Material.Chat.outboundAttr

        case .inbound:
            Color.Material.Chat.inboundAttr
        }
    }

    var body: some View {
        HStack(spacing: UIConstants.smallSpacing) {
            Text(ChatDateFormatting.chatBubbleTimeString(for: message.ts))
                .font(.sub1)
                .foregroundStyle(attribiteTextColor)
                .opacity(0.6)

            if message.direction == .outbound {
                OutboundMessageStatusView(
                    message: message,
                    attribiteTextColor: attribiteTextColor
                )
            } else {
                InboundMessageStatusView(
                    message: message,
                    attribiteTextColor: attribiteTextColor
                )
            }
        }
        .padding(.vertical, message.isAttachment ? 2 : 0)
        .padding(.horizontal, message.isAttachment ? 4 : 0)
        .background {
            if message.isAttachment {
                Capsule()
                    .fill(.regularMaterial)
            }
        }
    }
}

private struct OutboundMessageStatusView: View {
    let message: Message
    let attribiteTextColor: Color

    var body: some View {
        HStack(spacing: 2) {
            if message.encryption == .omemoEncrypted || message.encryption == .omemoDecrypted || message.encryption == .omemoNotForThisDevice {
                Image(systemName: "lock.fill")
            }

            switch message.status {
            case .sent:
                Image(systemName: "paperplane.fill")

            case .delivered:
                Image(systemName: "checkmark")

            case .pending:
                Image(systemName: "clock.fill")

            case .failed:
                Image(systemName: "exclamationmark.circle.fill")
            }
        }
        .font(.sub1)
        .foregroundStyle(attribiteTextColor)
    }
}

private struct InboundMessageStatusView: View {
    let message: Message
    let attribiteTextColor: Color

    var body: some View {
        if message.encryption == .omemoEncrypted || message.encryption == .omemoDecrypted || message.encryption == .omemoNotForThisDevice {
            Image(systemName: "lock.fill")
                .font(.sub1)
                .foregroundStyle(attribiteTextColor)
        }
    }
}
