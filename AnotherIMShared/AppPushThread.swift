import Foundation

/// The notification thread of a chat: `<account>|<chat>`, both lowercased,
/// the chat a contact's or a room's bare JID, or a room's private message's
/// `room@service/nick`, a thread of its own (anotherim-js keys its notices by
/// that JID). The notification service
/// extension sets it as each message notice's `threadIdentifier`, and the
/// app withdraws a chat's notices by it when the chat's read point moves.
///
/// The thread and not the notification's identifier: iOS names a pushed
/// notification itself, a random id or the push's `apns-collapse-id` (the
/// per-chat tag anotherim-server's mod_apush sends, opaque to everyone but
/// the server), and the extension cannot change it.
enum AppPushThread {
    static func identifier(account: String, chat: String) -> String {
        "\(account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(chat.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
    }

    static func bareJID(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/") else { return trimmed.lowercased() }
        return String(trimmed[..<slash]).lowercased()
    }
}
