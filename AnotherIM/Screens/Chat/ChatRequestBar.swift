import SwiftUI

/// A contact request answered in the asker's chat (anotherim-js views/request-bar.ts): a slim bar under
/// the header while they wait for an answer, with Accept and Decline. Accept lets them see us and asks
/// to see them; Decline refuses, and asks first whether to report them, where they can be reported.
/// The asker's own name for themselves always stands with their address and is never saved.
@MainActor
final class ChatContactRequest: ObservableObject {
    /// The request still unanswered; nil when there is none.
    @Published private(set) var asking: Asking?
    /// A gateway the account's server lists, asking once linked: it says it is that gateway, not a stranger.
    @Published private(set) var gateway: GatewayEntry?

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
        findGateway(api: runtime.api)
    }

    /// The gateways are read once per account, apart from the bar, which shows meanwhile.
    private func findGateway(api: TackyAPI) {
        let gateways = GatewayList.shared
        let owner = owner
        let peer = peer.rawValue.lowercased()
        let match = { [weak self] in
            self?.gateway = gateways.gateways(of: owner).first { $0.jid == peer }
        }
        if gateways.isLoaded(owner) {
            match()
        } else {
            Task {
                await gateways.load(owner, api: api)
                match()
            }
        }
    }

    /// Mutual in one action: `roster approve` lets them see us and asks back; no name a stranger chose is
    /// saved, a gateway's goes in as its name.
    func accept() async {
        guard let runtime else { return }
        asking = nil
        if let gateway {
            await runtime.api.rosterRename(owner.rawValue, jid: peer.rawValue, name: gateway.title)
        }
        await ContactActions.approve(runtime, owner: owner, jid: peer)
    }

    func decline() async {
        guard let runtime else { return }
        asking = nil
        await ContactActions.deny(runtime, owner: owner, jid: peer)
    }

    /// Who asks: their own name always with their address, "Mom" alone could be anybody; a gateway by its network.
    func who(chatName: String) -> String {
        if let gateway {
            let network = gateway.network.name
            return String(localized: "Chat.request.gateway", defaultValue: "The \(network) gateway you linked")
        }
        let claimed = asking?.nick.isEmpty == false ? asking?.nick ?? "" : chatName
        let address = peer.rawValue
        return claimed.isEmpty || claimed == address ? address : "\(claimed) · \(address)"
    }

    /// The same, or nil when the header above already says all of it: this name over this address, or
    /// the address alone.
    func who(chatName: String, headerAddress: String?) -> String? {
        let line = who(chatName: chatName)
        let header = headerAddress.map { "\(chatName) · \($0)" } ?? chatName
        return gateway == nil && line == header ? nil : line
    }
}

/// The request's panel under the header: who asks, unless the header says it, and their words, then
/// the two answers as halves of the full width, the preferred one in the heavier weight as in an alert.
struct ChatRequestBar: View {
    @ObservedObject var request: ChatContactRequest
    let chatName: String
    /// the address the header shows under the name, nil when it shows none
    let headerAddress: String?
    let onDecline: () -> Void

    private static let answerHeight: CGFloat = 44

    var body: some View {
        if let asking = request.asking {
            VStack(spacing: 0) {
                VStack(spacing: SharedStyle.Space.x2) {
                    if let who = request.who(chatName: chatName, headerAddress: headerAddress) {
                        Text(who)
                            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(request.gateway != nil
                        ? String(localized: "Chat.request.gatewayLine", defaultValue: "Asks to see your status")
                        : asking.line.isEmpty
                        ? String(localized: "Chat.request.line", defaultValue: "Wants to be your contact")
                        : asking.line)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.top, SharedStyle.Space.x8)

                HStack(spacing: 0) {
                    answer(
                        String(localized: "Chat.request.decline", defaultValue: "Decline"),
                        id: "chat.request.decline",
                        action: onDecline
                    )
                    Divider()
                        .padding(.vertical, SharedStyle.Space.x12)
                    answer(
                        String(localized: "Chat.request.accept", defaultValue: "Accept"),
                        id: "chat.request.accept",
                        preferred: true
                    ) {
                        Task { await request.accept() }
                    }
                }
                .frame(height: Self.answerHeight)
            }
            .frame(maxWidth: .infinity)
            .background(.bar)
            .overlay(alignment: .bottom) { Divider() }
        }
    }

    private func answer(_ title: String, id: String, preferred: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(preferred ? SharedStyle.Fonts.body.weight(.semibold) : SharedStyle.Fonts.body)
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
