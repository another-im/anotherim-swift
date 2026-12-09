import Foundation

// A row of a chat as the methods name it, by the row's own id as
// anotherim-js names every row since libtacky 1.2 (protocol/message-key.ts).
// Since libtacky 1.3 every method takes `-id` alone (`-timestamp` is gone);
// the stamp case below stays for a key's local identity only.

/// One of the account's own pins of a chat and the row it names on this
/// device. libtacky 1.3 dropped `chats pin_message` and `pinned_messages`
/// for its sync store, which nothing here reads yet: no pin is kept.
struct ChatPin: Equatable, Sendable {
    /// when it was pinned
    var at: Int64
    /// the id every device of the account finds the message by
    var id: String
    /// the stored message's own id on this device; empty while not stored here
    var messageId: String?
    /// the stored message's stamp on this device; 0 while not stored here
    var timestamp: Int64
}

/// A row of a chat: libtacky's `Message.id`, which never changes while the
/// row lives, else its stamp for a row the backend gave no id (anotherim-js
/// `MsgKey`).
enum TackyMessageKey: Hashable, Sendable {
    case id(String)
    case timestamp(Int64)

    /// The key of a row: its id, else its stamp; `nil` for neither.
    init?(_ message: TackyMessage) {
        self.init(id: message.rowID, timestamp: message.timestamp)
    }

    /// The row a pin names on this device: `message_id`, else its stamp;
    /// `nil` while the message is not stored here (anotherim-js `pinKey`).
    init?(_ pin: ChatPin) {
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
    /// The one stored row at `timestamp`, for a pin whose row the chat's
    /// window does not hold: `message goto` from the store alone, nothing
    /// either side, never the archive (anotherim-js state/pins.ts `row`).
    func messageStoredRow(_ acc: String, chat: String, timestamp: Int64) async throws -> [TackyMessage] {
        try await messageGoto(acc, chat: chat, date: timestamp, limit: 1, tag: "\(chat)/pin", source: "local").messages
    }
}
