import SwiftUI

/// A contact request answered in the chat (style guide 4в26): a strip under the bar, all centred, who asks over
/// their words, and the two answers halving its width, Decline and Accept in bold.
struct ChatRequestBar: View {
    @ObservedObject var request: ChatContactRequest
    let chatName: String
    /// the stranger's address the header shows under the name, if it does
    var headerAddress: String?
    let onDecline: () -> Void

    var body: some View {
        if request.asking != nil {
            KitStrip {
                VStack(spacing: SharedStyle.Space.x2) {
                    if let who = request.who(chatName: chatName, headerAddress: headerAddress) {
                        Text(who)
                            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(request.lineText)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                    KitStripAnswers(
                        declineTitle: ChatContactRequest.declineTitle,
                        acceptTitle: ChatContactRequest.acceptTitle,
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
