import SwiftUI

/// "Ask to be a contact before messaging" (anotherim-js state/presence-gate.ts
/// and views/contacts-first.ts): where the server bounces a message to anyone
/// who has not granted us their presence (mod_block_strangers), a 1:1 chat
/// with such a person has no composer, only the request or the wait for it.
///
/// Rooms, the self chat and anyone who granted us their presence (`to`,
/// `both`) keep the composer; so does everyone else while the switch is off,
/// unless the server has just bounced a message, which asks even then. A
/// contact behind a gateway (Telegram, Matrix...) keeps it too: the gateway
/// delivers to its network, and adds its contacts with no subscription the
/// server would let it set; only a bounce asks there (anotherim-js #177).
enum ChatPresenceGateState: Equatable {
    case open
    case ask
    case waiting
    case bounced

    /// Where the person stands with us: the chat row's subscription and our
    /// request, else the roster's for a chat with no row yet (a stranger
    /// written to from a contact page or a search).
    struct Standing: Equatable {
        let subscription: String
        let ask: String
    }

    /// `bounced` is read only where it decides: the scan of the window
    /// (`strangerBounced`) is not run for a contact.
    static func state(
        standing: Standing?,
        isRoom: Bool,
        isSelfChat: Bool,
        bounced: @autoclosure () -> Bool,
        askFirst: Bool,
        behindGateway: Bool = false
    ) -> Self {
        // A chat whose standing is not read yet keeps its composer until it is.
        guard !isRoom, !isSelfChat, let standing else { return .open }
        if standing.subscription == "to" || standing.subscription == "both" { return .open }
        let bounced = bounced()
        if !askFirst || behindGateway, !bounced { return .open }
        if standing.ask == "subscribe" { return .waiting }
        return bounced ? .bounced : .ask
    }

    /// The newest outgoing row decides: bounced as a stranger (`failed` with
    /// the server's `policy-violation`), or through; pending rows say nothing.
    static func strangerBounced(_ messages: [TackyMessage]) -> Bool {
        for message in messages.reversed() where message.isOutgoing {
            switch message.serverStatus {
            case "failed":
                return message.failReason == "policy-violation"

            case "sent", "delivered", "acked":
                return false

            default:
                continue
            }
        }
        return false
    }

    /// The gate's line, in the web's words.
    func text(name: String) -> String {
        switch self {
        case .open:
            ""

        case .ask:
            String(
                localized: "Chat.presenceGate.ask",
                defaultValue: "\(name) is not a contact yet. Ask first; messages to strangers are not delivered here"
            )

        case .waiting:
            String(
                localized: "Chat.presenceGate.waiting",
                defaultValue: "Waiting for \(name) to accept your contact request"
            )

        case .bounced:
            String(
                localized: "Chat.presenceGate.bounced",
                defaultValue: "Not delivered: \(name) has not accepted you as a contact yet. Ask first"
            )
        }
    }
}

/// The gate in the composer's place: its line and, unless a request is
/// already out, Send request (a roster add, which asks for their presence);
/// beside it Report…, for a stranger who wrote first.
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
            HStack(spacing: SharedStyle.Space.x6) {
                if state != .waiting {
                    Button(String(localized: "Chat.presenceGate.send", defaultValue: "Send request"), action: onAsk)
                        .buttonStyle(.borderedProminent)
                }
                if let onReport {
                    Button(String(localized: "Report.action", defaultValue: "Report…"), role: .destructive, action: onReport)
                        .buttonStyle(.bordered)
                }
            }
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SharedStyle.Space.x12)
        .padding(.vertical, SharedStyle.Space.x8)
        .materialBackground()
    }
}
