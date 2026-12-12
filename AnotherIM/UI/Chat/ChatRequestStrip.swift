import SwiftUI

/// A contact request answered in the chat (style guide 4в26): a strip under the bar, all centred, who asks over
/// their words, and the two answers halving its width, Decline and Accept in bold.
struct ChatRequestBar: View {
    @ObservedObject var request: ChatContactRequest
    let chatName: String
    let onDecline: () -> Void

    var body: some View {
        if let asking = request.asking {
            KitStrip {
                VStack(spacing: SharedStyle.Space.x2) {
                    Text(request.who(chatName: chatName))
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(request.gateway != nil
                        ? String(localized: "Chat.request.gatewayLine", defaultValue: "Asks to see your status")
                        : asking.line.isEmpty
                        ? String(localized: "Chat.request.line", defaultValue: "Wants to be your contact")
                        : asking.line)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                    KitStripAnswers(
                        declineTitle: String(localized: "Chat.request.decline", defaultValue: "Decline"),
                        acceptTitle: String(localized: "Chat.request.accept", defaultValue: "Accept"),
                        onDecline: onDecline,
                        onAccept: { Task { await request.accept() } }
                    )
                }
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            }
        }
    }
}

/// Settings' "Ask to be a contact before messaging", or a bounce, in the composer's place: why, Send request, and
/// Report… for a stranger who wrote first.
struct ChatPresenceGate: View {
    let state: ChatPresenceGateState
    let name: String
    let onAsk: () -> Void
    var onReport: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            Text(state.text(name: name))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.updatesFrequently)
            HStack(spacing: SharedStyle.Space.x8) {
                if state != .waiting {
                    Button(String(localized: "Chat.presenceGate.send", defaultValue: "Send request"), action: onAsk)
                        .buttonStyle(.kitChip)
                }
                if let onReport {
                    Button(String(localized: "Report.action", defaultValue: "Report…"), action: onReport)
                        .buttonStyle(.kitChipDestructive)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, SharedStyle.Space.x4)
    }
}
