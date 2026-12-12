import SwiftUI

/// Who sends, among several accounts (anotherim-js composer.ts "send as"): the sending account's picture
/// in the field, and the other accounts that hold this same chat and are connected now, to open it on.
@MainActor
final class ChatSendAs: ObservableObject {
    /// The other accounts to open this chat on.
    @Published private(set) var others: [BareJID] = []

    let owner: BareJID
    let chatJID: String
    private let enabled: () async -> [BareJID]
    private weak var runtime: XMPPRuntime?
    private var eventsTask: Task<Void, Never>?

    init(owner: BareJID, chatJID: String, enabled: @escaping () async -> [BareJID]) {
        self.owner = owner
        self.chatJID = chatJID
        self.enabled = enabled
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
            let rows = (try? await runtime.api.chatList(account.rawValue)) ?? []
            if rows.contains(where: { RoomAddress.sameChat($0.jid, chatJID) && $0.closed != true }) {
                holding.insert(account)
            }
        }
        let found = Self.others(owner: owner, enabled: accounts, connected: connected, holding: holding)
        if found != others { others = found }
    }

    /// the accounts switched on, in their order, that are connected and have this chat open in their list
    nonisolated static func others(owner: BareJID, enabled: [BareJID], connected: Set<BareJID>, holding: Set<BareJID>) -> [BareJID] {
        enabled.filter { $0 != owner && connected.contains($0) && holding.contains($0) }
    }
}

extension EnvironmentValues {
    /// puts another chat in a pushed chat's place, so back leaves both; nil in the pane, which swaps its own
    @Entry var replaceChat: (@MainActor (ChatViewModel) -> Void)?
}
