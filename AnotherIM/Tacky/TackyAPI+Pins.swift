import Foundation

// The account's own pinned messages (`chats pin_message`, `unpin_message`,
// `pinned_messages`; HANDBOOK §chats), named by the row's own id as
// anotherim-js names every row since libtacky 1.2 (protocol/message-key.ts).

/// A row of a chat: libtacky's `Message.id`, which never changes while the
/// row lives, else its stamp for a row the backend gave no id (anotherim-js
/// `MsgKey`). Since libtacky 1.3 a method names a row by its id alone.
enum TackyMessageKey: Hashable, Sendable {
    case id(String)
    case timestamp(Int64)

    /// The key of a row: its id, else its stamp; `nil` for neither.
    init?(_ message: TackyMessage) {
        self.init(id: message.rowID, timestamp: message.timestamp)
    }

    /// The row a pin names on this device: `message_id`, else its stamp;
    /// `nil` while the message is not stored here (anotherim-js `pinKey`).
    init?(_ pin: TackyTypes.PinnedMessage) {
        self.init(id: pin.messageId ?? "", timestamp: pin.timestamp)
    }

    private init?(id: String, timestamp: Int64) {
        if !id.isEmpty {
            self = .id(id)
        } else if timestamp > 0 {
            self = .timestamp(timestamp)
        } else {
            return nil
        }
    }

    var id: String? {
        if case .id(let value) = self { return value }
        return nil
    }

    var timestamp: Int64? {
        if case .timestamp(let value) = self { return value }
        return nil
    }
}

extension TackyAPI {
    /// Pin a message for this account, on every device of ours; answers the
    /// chat's pins in the order they were pinned. Nothing is told to the chat.
    func chatPinMessage(_ acc: String, jid: String, id: String) async throws -> [TackyTypes.PinnedMessage] {
        try await backend.call(TackyWire.Chats.pinMessage(acc: acc, jid: jid, id: id))
    }

    /// Unpin a message; answers the pins left.
    func chatUnpinMessage(_ acc: String, jid: String, id: String) async throws -> [TackyTypes.PinnedMessage] {
        try await backend.call(TackyWire.Chats.unpinMessage(acc: acc, jid: jid, id: id))
    }

    /// The one stored row at `timestamp`, for a pin whose row the chat's
    /// window does not hold: `message goto` from the store alone, nothing
    /// either side, never the archive (anotherim-js state/pins.ts `row`).
    func messageStoredRow(_ acc: String, chat: String, timestamp: Int64) async throws -> [TackyMessage] {
        try await messageGoto(acc, chat: chat, date: timestamp, limit: 1, tag: "\(chat)/pin", source: "local").messages
    }
}
