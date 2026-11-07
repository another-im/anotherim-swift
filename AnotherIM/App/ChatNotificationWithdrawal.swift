import UserNotifications

/// The push extension files a chat's notices under the chat's thread
/// identifier (`AppPushThread`); when the chat's read point moves, those
/// are taken off the lock screen here (C12: "notifications for a chat are
/// withdrawn when its read point moves"). By the thread, never by the
/// notification's identifier, which iOS sets (a random id, or the push's
/// `apns-collapse-id`) and which names no chat.
enum ChatNotificationWithdrawal {
    static func thread(account: BareJID, chat: String) -> String {
        AppPushThread.identifier(account: account.rawValue, chat: chat)
    }

    /// The identifiers of the delivered notices in `thread`.
    static func identifiers(in thread: String, of delivered: [(identifier: String, thread: String)]) -> [String] {
        delivered.filter { $0.thread == thread }.map(\.identifier)
    }

    /// Async so that a background push's handler can wait for it before
    /// iOS suspends the app again.
    static func withdraw(account: BareJID, chat: String) async {
        let chatThread = Self.thread(account: account, chat: chat)
        let center = UNUserNotificationCenter.current()
        let delivered = await center.deliveredNotifications()
        let withdrawn = Self.identifiers(
            in: chatThread,
            of: delivered.map { (identifier: $0.request.identifier, thread: $0.request.content.threadIdentifier) }
        )
        guard !withdrawn.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: withdrawn)
    }
}
