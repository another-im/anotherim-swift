import SwiftfulRouting
import SwiftUI

extension View {
    /// open the chat of a tapped notice (`NoticeTapInbox`), from the tabs
    func noticeTaps() -> some View {
        modifier(NoticeTapPresenter())
    }
}

/// the thread (`AppPushThread`) of the notice tapped last, a push's or a local one's, held until the
/// tabs are up: a tap that launched the app or came while the store was locked waits for the unlock, and one that
/// brings the app back waits for the auto-lock's say, as the tabs of before are still up under it
@MainActor
final class NoticeTapInbox: ObservableObject {
    @Published private(set) var thread: String?
    @Published private(set) var isHeld = false

    func receive(thread: String) {
        guard !thread.isEmpty else { return }
        self.thread = thread
    }

    func hold(_ held: Bool) {
        if isHeld != held { isHeld = held }
    }

    func take() -> String? {
        guard !isHeld else { return nil }
        defer { thread = nil }
        return thread
    }
}

/// the chat a notice's thread, `<account>|<chat>`, names
enum NoticeTapRoute {
    /// the enabled account the thread starts with, and the chat after it
    static func chat(thread: String, accounts: [BareJID]) -> (account: BareJID, chat: String)? {
        let named = accounts
            .map { (account: $0, prefix: AppPushThread.identifier(account: $0.rawValue, chat: "")) }
            .filter { thread.hasPrefix($0.prefix) }
            .max { $0.prefix.count < $1.prefix.count }
        guard let named else { return nil }
        let chat = String(thread.dropFirst(named.prefix.count))
        return chat.isEmpty ? nil : (named.account, chat)
    }

    /// the account's chat list row whose thread is this one
    static func row(thread: String, account: BareJID, rows: [ChatEntry]) -> ChatEntry? {
        rows.first { AppPushThread.identifier(account: account.rawValue, chat: $0.bareJID, isPrivate: $0.jid.contains("/")) == thread }
    }
}

struct NoticeTapPresenter: ViewModifier {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane

    func body(content: Content) -> some View {
        content
            .onReceive(env.noticeTaps.$thread.combineLatest(env.noticeTaps.$isHeld)) { thread, isHeld in
                guard thread != nil, !isHeld else { return }
                Task { @MainActor in await open() }
            }
    }

    private func open() async {
        guard env.rootState == .main, let thread = env.noticeTaps.take(),
              let accounts = try? await env.enabledAccounts(),
              let (owner, chat) = NoticeTapRoute.chat(thread: thread, accounts: accounts)
        else { return }
        // a phone's chat already on top is not pushed again
        if chatPane == nil, env.chatLooking.isOnScreen(thread: thread) { return }
        let rows = (try? await env.xmppRuntime().api.chatList(owner.rawValue)) ?? []
        let row = NoticeTapRoute.row(thread: thread, account: owner, rows: rows)
        // with no row, an address with a resource is a room's private message or a secret chat that is no more
        let isInRoom = AppPushThread.isPrivate(chat) { bare in rows.contains { $0.isRoom && $0.bareJID.lowercased() == bare } || AppMuteMirror.load().isRoom(bare) }
        if let entry = row ?? (isInRoom ? ChatEntry.privateMessage(jid: chat) : nil), let chat = ChatViewModel(appEnv: env, owner: owner, privateChat: entry) {
            router.showChat(in: chatPane, chat)
        } else if let peer = try? BareJID(row?.bareJID ?? chat) {
            router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: row, isRoom: row?.isRoom ?? AppMuteMirror.load().isRoom(peer.rawValue)))
        }
    }
}
