import SwiftfulRouting
import SwiftUI

extension View {
    /// open the chat of a tapped notice (`NoticeTapInbox`), from the tabs
    func noticeTaps() -> some View {
        modifier(NoticeTapPresenter())
    }
}

/// the thread (`AppPushThread`) of the notice tapped last, a push's or a local one's, held until the
/// tabs are up: a tap that launched the app or came while the store was locked waits for the unlock
@MainActor
final class NoticeTapInbox: ObservableObject {
    @Published private(set) var thread: String?

    func receive(thread: String) {
        let thread = thread.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !thread.isEmpty else { return }
        self.thread = thread
    }

    func take() -> String? {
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
        rows.first { AppPushThread.identifier(account: account.rawValue, chat: $0.bareJID, isPrivate: $0.isPrivateInRoom) == thread }
    }
}

struct NoticeTapPresenter: ViewModifier {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.chatPane) private var chatPane

    func body(content: Content) -> some View {
        content
            .onReceive(env.noticeTaps.$thread) { thread in
                guard thread != nil else { return }
                Task { @MainActor in await open() }
            }
    }

    private func open() async {
        guard let thread = env.noticeTaps.take(),
              let accounts = try? await env.enabledAccounts(),
              let (owner, chat) = NoticeTapRoute.chat(thread: thread, accounts: accounts)
        else { return }
        // a phone's chat already on top is not pushed again
        if chatPane == nil, env.chatLooking.isOnScreen(thread: thread) { return }
        let rows = (try? await env.xmppRuntime().api.chatList(owner.rawValue)) ?? []
        let row = NoticeTapRoute.row(thread: thread, account: owner, rows: rows)
        if let entry = row ?? ChatEntry.privateMessage(jid: chat), let room = entry.privateRoom {
            router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: owner, peer: room, entry: entry, displayName: entry.privateNick))
        } else if let peer = try? BareJID(row?.bareJID ?? chat) {
            router.showChat(in: chatPane, ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: row, isRoom: row?.isRoom ?? AppMuteMirror.load().isRoom(peer.rawValue)))
        }
    }
}
