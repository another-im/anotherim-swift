import SwiftUI

/// A contact request answered in the asker's chat (anotherim-js views/request-bar.ts): a slim bar under
/// the header while they wait for an answer, with Accept and Decline. Accept lets them see us and asks
/// to see them; Decline refuses, and asks first whether to report them, where they can be reported.
/// The asker's own name for themselves always stands with their address and is never saved.
@MainActor
final class ChatContactRequest: ObservableObject {
    /// The request still unanswered; nil when there is none.
    @Published private(set) var asking: Asking?

    struct Asking: Equatable {
        /// What they call themselves, '' when nothing.
        let nick: String
        /// The words that came with the request.
        let line: String
    }

    let owner: BareJID
    let peer: BareJID
    private weak var runtime: XMPPRuntime?
    private var eventsTask: Task<Void, Never>?

    init(owner: BareJID, peer: BareJID) {
        self.owner = owner
        self.peer = peer
    }

    deinit {
        eventsTask?.cancel()
    }

    func start(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        self.runtime = runtime
        let owner = owner
        let peer = peer
        let events = await runtime.events { event in
            guard event.account == owner else { return false }
            switch event.kind {
            case .rosterSubscribe(let jid, _, _, _, _), .rosterChanged(_, let jid):
                return jid.isEmpty || (try? BareJID(jid)) == peer

            default:
                return false
            }
        }
        eventsTask = Task { [weak self] in
            for await _ in events {
                guard !Task.isCancelled else { return }
                await self?.read()
            }
        }
        await read()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    func read() async {
        guard let runtime else { return }
        let requests = await runtime.subscriptionRequests(for: owner)
        guard let nick = requests[peer] else {
            asking = nil
            return
        }
        asking = Asking(nick: nick, line: await runtime.subscriptionRequestLine(peer, account: owner))
    }

    /// Mutual in one action: `roster approve` lets them see us and asks back; no name is saved.
    func accept() async {
        guard let runtime else { return }
        asking = nil
        await runtime.api.rosterApprove(owner.rawValue, jid: peer.rawValue)
        await runtime.forgetSubscriptionRequest(peer, account: owner)
    }

    func decline() async {
        guard let runtime else { return }
        asking = nil
        await runtime.api.rosterDeny(owner.rawValue, jid: peer.rawValue)
        await runtime.forgetSubscriptionRequest(peer, account: owner)
    }

    /// Who asks: their own name always with their address, "Mom" alone could be anybody.
    func who(chatName: String) -> String {
        let claimed = asking?.nick.isEmpty == false ? asking?.nick ?? "" : chatName
        let address = peer.rawValue
        return claimed.isEmpty || claimed == address ? address : "\(claimed) · \(address)"
    }
}

/// The request's bar under the header, in the notices' plain style.
struct ChatRequestBar: View {
    @ObservedObject var request: ChatContactRequest
    let chatName: String
    let onDecline: () -> Void

    var body: some View {
        if let asking = request.asking {
            HStack(spacing: SharedStyle.Space.x8) {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(request.who(chatName: chatName))
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(asking.line.isEmpty
                        ? String(localized: "Chat.request.line", defaultValue: "Wants to be your contact")
                        : asking.line)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(String(localized: "Chat.request.decline", defaultValue: "Decline"), action: onDecline)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("chat.request.decline")
                Button(String(localized: "Chat.request.accept", defaultValue: "Accept")) {
                    Task { await request.accept() }
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("chat.request.accept")
            }
            .controlSize(.small)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x8)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }
}
