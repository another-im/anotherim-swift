import Foundation

/// Which chats are on screen, told to libtacky (`chats show`, `hide`): a
/// chat shown while the app is active (`conn set_active`) is looked at, and
/// `notify <Notify>` never alerts for it (anotherim-js state/chat-screen.ts).
///
/// A chat is shown while its screen is on top (ChatViewModel `show`/`hide`)
/// and the app in front: the scene active, and on a Mac the screen neither
/// locked nor asleep. Anything else hides it at once: another app in front
/// of the Mac's window (the scene goes inactive), the window minimised or
/// hidden, the phone's background or lock. libtacky keeps it in memory, so
/// a chat on screen is shown again when its account's session comes up.
@MainActor
final class ChatLooking {
    struct Chat: Hashable, Sendable {
        let account: String
        let jid: String
    }

    /// What goes to libtacky: `true` shows the chat, `false` hides it.
    var tell: (_ show: Bool, _ chat: Chat) async -> Void = { _, _ in }

    /// how many screens show each chat (two windows may show one chat)
    private var screens: [Chat: Int] = [:]
    /// what libtacky was told is shown
    private var shown: Set<Chat> = []
    private(set) var inFront = false
    /// the frames go out in order, a show never after the hide that follows it
    private var queue: Task<Void, Never>?
    private var eventsTask: Task<Void, Never>?

    deinit {
        eventsTask?.cancel()
    }

    func start(runtime: XMPPRuntime) {
        guard eventsTask == nil else { return }
        let api = runtime.api
        tell = { show, chat in
            if show {
                await api.chatsShow(chat.account, jid: chat.jid)
            } else {
                await api.chatsHide(chat.account, jid: chat.jid)
            }
        }
        eventsTask = Task { @MainActor [weak self] in
            let events = await runtime.events { event in
                if case .connectionState(.ready) = event.kind { return true }
                return false
            }
            for await event in events {
                guard let self else { return }
                if let account = event.account { sessionUp(account: account.rawValue) }
            }
        }
        // what was on screen before the backend was there
        for chat in shown { send(true, chat) }
    }

    func opened(account: BareJID, chat: String) {
        screens[Chat(account: account.rawValue, jid: chat), default: 0] += 1
        sync()
    }

    func closed(account: BareJID, chat: String) {
        let key = Chat(account: account.rawValue, jid: chat)
        let left = (screens[key] ?? 1) - 1
        screens[key] = left > 0 ? left : nil
        sync()
    }

    func setInFront(_ front: Bool) {
        guard front != inFront else { return }
        inFront = front
        sync()
    }

    /// Whether a notice of `thread` (`AppPushThread`) is of a chat the user is looking at.
    func isLooking(thread: String) -> Bool {
        inFront && isOnScreen(thread: thread)
    }

    /// whether a screen of the chat of `thread` is on top, the app in front or not
    func isOnScreen(thread: String) -> Bool {
        // a chat's address has a resource only for a room's private message, `room@service/nick`, and a secret chat
        screens.keys.contains { AppPushThread.identifier(account: $0.account, chat: ChatEntry.stripJoin($0.jid), isPrivate: $0.jid.contains("/")) == thread }
    }

    /// The session came up: what is on screen is shown again, should libtacky have lost it.
    private func sessionUp(account: String) {
        for chat in shown where chat.account == account {
            send(true, chat)
        }
    }

    private func sync() {
        let wanted = inFront ? Set(screens.keys) : []
        for chat in shown.subtracting(wanted) {
            send(false, chat)
        }
        for chat in wanted.subtracting(shown) {
            send(true, chat)
        }
        shown = wanted
    }

    private func send(_ show: Bool, _ chat: Chat) {
        let previous = queue
        let tell = tell
        queue = Task {
            await previous?.value
            await tell(show, chat)
        }
    }
}
