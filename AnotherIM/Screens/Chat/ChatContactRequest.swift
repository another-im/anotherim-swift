import Foundation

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
            if asking != nil { asking = nil }
            return
        }
        let next = Asking(nick: nick, line: await runtime.subscriptionRequestLine(peer, account: owner))
        if asking != next { asking = next }
        findGateway(api: runtime.api)
    }

    /// The gateways are read once per account, apart from the bar, which shows meanwhile.
    private func findGateway(api: TackyAPI) {
        let gateways = GatewayList.shared
        let owner = owner
        let peer = peer.rawValue.lowercased()
        let match = { [weak self] in
            let found = gateways.gateways(of: owner).first { $0.jid == peer }
            if self?.gateway != found { self?.gateway = found }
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
        await runtime.api.rosterApprove(owner.rawValue, jid: peer.rawValue)
        await runtime.forgetSubscriptionRequest(peer, account: owner)
    }

    func decline() async {
        guard let runtime else { return }
        asking = nil
        await runtime.api.rosterDeny(owner.rawValue, jid: peer.rawValue)
        await runtime.forgetSubscriptionRequest(peer, account: owner)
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
}

// what the rebuilt chat's request bar (AnotherIM/UI/Chat) shows
extension ChatContactRequest {
    /// The same, or nil when the header above already says all of it: this name over this address, or
    /// the address alone.
    func who(chatName: String, headerAddress: String?) -> String? {
        let line = who(chatName: chatName)
        let header = headerAddress.map { "\(chatName) · \($0)" } ?? chatName
        return gateway == nil && line == header ? nil : line
    }

    // the bar's words

    static var line: String { String(localized: "Chat.request.line", defaultValue: "Wants to be your contact") }
    static var gatewayLine: String { String(localized: "Chat.request.gatewayLine", defaultValue: "Asks to see your status") }

    /// the line under who asks: a gateway's, else the words that came, else the request's own
    var lineText: String {
        if gateway != nil { return Self.gatewayLine }
        return asking.map { $0.line.isEmpty ? Self.line : $0.line } ?? Self.line
    }
    static var acceptTitle: String { String(localized: "Chat.request.accept", defaultValue: "Accept") }
    static var declineTitle: String { String(localized: "Chat.request.decline", defaultValue: "Decline") }
    static var declineQuestion: String { String(localized: "Chat.request.declineTitle", defaultValue: "Decline the contact request?") }
    static var declineAndReport: String { String(localized: "Chat.request.declineReport", defaultValue: "Decline and Report…") }
}
