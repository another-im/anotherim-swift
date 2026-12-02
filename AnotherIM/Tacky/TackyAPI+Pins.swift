import Foundation

// A row of a chat as the methods name it, by the row's own id as
// anotherim-js names every row since libtacky 1.2 (protocol/message-key.ts),
// and the reads the account's own pinned messages need (`ChatPinStore`).
// Since libtacky 1.3 every method takes `-id` alone (`-timestamp` is gone);
// the stamp case below stays for a key's local identity only.

/// A row of a chat as a method names it: libtacky's `Message.id`, which
/// never changes while the row lives, else its stamp for a row the backend
/// gave no id, a local identity only: no method takes `-timestamp` since
/// libtacky 1.3 (anotherim-js `MsgKey`, `keyArgs`).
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
    /// The stored row an id names (a stanza-id, an origin-id, our own send
    /// id): `message goto_reply` by the id, one row; nil while the message is
    /// not stored here (anotherim-js state/pins.ts `#lookUp`).
    func messageStoredRow(_ acc: String, chat: String, id: String) async -> (timestamp: Int64, rowID: String)? {
        guard let reply = try? await backend.request(TackyWire.Message.gotoReply(acc: acc, chat: chat, replyId: id, limit: 1)) else { return nil }
        let found = GotoResult(reply)
        guard found.anchor > 0 else { return nil }
        return (found.anchor, found.messages.first { $0.timestamp == found.anchor }?.rowID ?? "")
    }

    /// The `-id` a method names the row by: libtacky 1.3 took `-timestamp`
    /// off every method, so a key that is a stamp alone (a row the backend
    /// gave no id, which 1.3 no longer writes) cannot be named and is refused
    /// here rather than sent as a frame the backend would refuse.
    static func wireID(_ key: TackyMessageKey) throws -> String {
        guard let id = key.id else { throw TackyError.badReply("message without an id") }
        return id
    }

    /// The one stored row at `timestamp`, for a pin whose row the chat's
    /// window does not hold: `message goto` from the store alone, nothing
    /// either side, never the archive (anotherim-js state/pins.ts `row`).
    func messageStoredRow(_ acc: String, chat: String, timestamp: Int64) async throws -> [TackyMessage] {
        try await messageGoto(acc, chat: chat, date: timestamp, limit: 1, tag: "\(chat)/pin", source: "local").messages
    }

    /// The chat's messages pinned for both or for everyone (https://ns.another.im/pin/0), oldest pin first.
    func chatsSharedPins(_ acc: String, chat: String) async throws -> [TackyTypes.SharedPin] {
        try await backend.call(TackyWire.Chats.sharedPins(acc: acc, jid: chat))
    }

    /// Pin for both or for everyone; the shared pins after it. Refused where we may not.
    func chatsPinShared(_ acc: String, chat: String, id: String) async throws -> [TackyTypes.SharedPin] {
        try await backend.call(TackyWire.Chats.pinShared(acc: acc, id: id, jid: chat))
    }

    func chatsUnpinShared(_ acc: String, chat: String, id: String) async throws -> [TackyTypes.SharedPin] {
        try await backend.call(TackyWire.Chats.unpinShared(acc: acc, id: id, jid: chat))
    }
}
