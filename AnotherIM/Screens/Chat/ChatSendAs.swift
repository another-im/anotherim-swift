import Foundation

/// Who sends, among several accounts (anotherim-js composer.ts "send as"): the sending account's picture
/// in the field, and the other accounts that hold this same chat and are connected now, to open it on.
@MainActor
final class ChatSendAs: ObservableObject {
    /// The other accounts to open this chat on.
    @Published private(set) var others: [BareJID] = []

    let owner: BareJID
    let chatJID: String
    private let enabled: () async -> [BareJID]
    /// whether an account's chat list holds this chat open, from the list's own copy: no list is read
    private let holds: @MainActor (BareJID) -> Bool
    private weak var runtime: XMPPRuntime?
    private var eventsTask: Task<Void, Never>?

    init(owner: BareJID, chatJID: String, enabled: @escaping () async -> [BareJID], holds: @escaping @MainActor (BareJID) -> Bool) {
        self.owner = owner
        self.chatJID = chatJID
        self.enabled = enabled
        self.holds = holds
    }

    deinit {
        eventsTask?.cancel()
    }

    func start(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        self.runtime = runtime
        let chatJID = chatJID
        let events = await runtime.events { event in
            switch event.kind {
            case .connectionState, .chatListChanged:
                return true

            case .chatListItem(let entry):
                return RoomAddress.sameChat(entry.jid, chatJID)

            case .chatListRemove(let jid):
                return RoomAddress.sameChat(jid, chatJID)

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

    private func read() async {
        guard let runtime else { return }
        let accounts = await enabled()
        var connected: Set<BareJID> = []
        var holding: Set<BareJID> = []
        for account in accounts where account != owner {
            guard await runtime.state(for: account).permitsOnlineActions else { continue }
            connected.insert(account)
            if holds(account) { holding.insert(account) }
        }
        let found = Self.others(owner: owner, enabled: accounts, connected: connected, holding: holding)
        if found != others { others = found }
    }

    /// the accounts switched on, in their order, that are connected and have this chat open in their list
    nonisolated static func others(owner: BareJID, enabled: [BareJID], connected: Set<BareJID>, holding: Set<BareJID>) -> [BareJID] {
        enabled.filter { $0 != owner && connected.contains($0) && holding.contains($0) }
    }

    /// the picture's spoken label
    nonisolated static func label(_ account: BareJID) -> String {
        String(localized: "Chat.sendAs.label", defaultValue: "Sending as \(account.rawValue)")
    }
}
