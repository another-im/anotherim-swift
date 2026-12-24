import Foundation

/// The notification thread of a chat: `<account>|<chat>`, the addresses
/// lowercased, the chat a contact's or a room's bare JID, or a room's private message's
/// `room@service/nick`, a thread of its own with the nick as it is, since Nick and nick
/// are two people (anotherim-js keys its notices by that JID): only a caller that knows the address is a room's occupant
/// keeps the nick, a contact's device's resource is dropped. The notification service
/// extension sets it as each message notice's `threadIdentifier`, and the
/// app withdraws a chat's notices by it when the chat's read point moves.
///
/// The thread and not the notification's identifier: iOS names a pushed
/// notification itself, a random id or the push's `apns-collapse-id` (the
/// per-chat tag anotherim-server's mod_apush sends, opaque to everyone but
/// the server), and the extension cannot change it.
enum AppPushThread {
    static func identifier(account: String, chat: String, isPrivate: Bool = false) -> String {
        let shown = isPrivate ? chatJID(chat) : bareJID(chat)
        return "\(account.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())|\(shown)"
    }

    /// The thread of an account's notices that name no chat (`AppPushTags`).
    static func senderless(account: String) -> String {
        identifier(account: account, chat: "")
    }

    static func isSenderless(_ thread: String) -> Bool {
        thread.hasSuffix("|")
    }

    /// whether `chat` names a room's occupant: a resource on an address `isRoom` knows as a room
    static func isPrivate(_ chat: String, isRoom: (String) -> Bool) -> Bool {
        chat.contains("/") && isRoom(bareJID(chat))
    }

    /// the address lowercased, the resource as it is
    static func chatJID(_ value: String) -> String {
        bareJID(value) + (value.firstIndex(of: "/").map { String(value[$0...]) } ?? "")
    }

    static func bareJID(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/") else { return trimmed.lowercased() }
        return String(trimmed[..<slash]).lowercased()
    }
}
