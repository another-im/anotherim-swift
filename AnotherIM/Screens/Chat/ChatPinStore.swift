import Foundation

/// One of the account's own pins of a chat: what the sync store keeps of it (`id`, `at`, `also`) and
/// the row its ids name on this device.
struct ChatPin: Equatable, Sendable {
    /// when it was pinned, in seconds
    var at: Int64
    /// the id every device of the account finds the message by
    var id: String
    /// the stored message's own id on this device; empty while the message is not stored here
    var messageId: String?
    /// the stored message's stamp on this device; 0 while the message is not stored here
    var timestamp: Int64
    /// the other ids the message goes by, tried after `id`
    var also: [String] = []
    /// a shared pin's: who pinned it (a bare JID in a 1:1 chat, a nick in a room), and whether we did
    var by = ""
    var own = false
}

/// How a chat's own pins are kept (anotherim-js state/pins.ts): the account's sync store, the key
/// `pins/<chat>` with `[{id, at, also}]` in pin order, `<chat>` the chat list's own key; a secret
/// chat's in this installation's setting `secret_pins`.
enum ChatPinStore {
    static let prefix = "pins/"
    static let secretSetting = "secret_pins"
    /// at most this many ids beside a pin's first
    static let maxAlso = 4

    static func key(_ jid: String) -> String {
        prefix + jid
    }

    /// a room's messages are named by the room's stanza-id
    static func isRoom(_ jid: String) -> Bool {
        jid.hasSuffix("?join")
    }

    /// The ids every device of the account finds a message by, the first the pin's `id`: in a room
    /// the room's stanza-id, else our own id (an origin-id is the occupant's to choose); elsewhere
    /// the stanza-id, the origin-id and our own id.
    static func ids(of message: TackyMessage, in jid: String) -> [String] {
        let candidates = isRoom(jid)
            ? [message.serverID.isEmpty ? message.ownID : message.serverID]
            : [message.serverID, message.originID, message.ownID]
        var ids: [String] = []
        for id in candidates where !id.isEmpty && !ids.contains(id) {
            ids.append(id)
        }
        return ids
    }

    /// the ids a stored pin is looked up and matched by: in a room its first alone
    static func ids(of pin: ChatPin, in jid: String) -> [String] {
        isRoom(jid) ? [pin.id] : [pin.id] + pin.also
    }

    /// the pins a stored value holds; one without an id is dropped
    static func stored(_ value: JSONValue?) -> [ChatPin] {
        (value?.array ?? []).compactMap { entry in
            guard let id = entry["id"].string, !id.isEmpty else { return nil }
            let also = entry["also"].arrayValue.compactMap(\.string).filter { !$0.isEmpty }
            return ChatPin(at: entry["at"].int64Value, id: id, messageId: nil, timestamp: 0, also: also)
        }
    }

    static func stored(_ text: String?) -> [ChatPin] {
        stored(text.flatMap { try? JSONValue.parse($0) })
    }

    /// the value kept for a list of pins
    static func value(_ pins: [ChatPin]) -> JSONValue {
        .array(pins.map { pin in
            var entry: [String: JSONValue] = ["id": .string(pin.id), "at": .number(Double(pin.at))]
            if !pin.also.isEmpty { entry["also"] = .array(pin.also.map(JSONValue.string)) }
            return .object(entry)
        })
    }

    /// The list with the message pinned at its foot; the list itself when a pin names the message
    /// already, nil for a message with no id to pin it by.
    static func pinning(_ message: TackyMessage, in jid: String, to list: [ChatPin], at now: Date) -> [ChatPin]? {
        let ids = ids(of: message, in: jid)
        guard let first = ids.first else { return nil }
        if list.contains(where: { pin in Self.ids(of: pin, in: jid).contains(where: ids.contains) }) { return list }
        let pin = ChatPin(at: Int64(now.timeIntervalSince1970), id: first, messageId: nil, timestamp: 0, also: Array(ids.dropFirst().prefix(maxAlso)))
        return list + [pin]
    }

    /// The list without the pins of a message: those this device found the row by (`here`, a pin
    /// from another device may name it by an id this one would not choose) and those naming one of
    /// the row's own ids.
    static func unpinning(_ message: TackyMessage?, here: Set<String>, in jid: String, from list: [ChatPin]) -> [ChatPin] {
        let ids = Set(message.map { Self.ids(of: $0, in: jid) } ?? [])
        return list.filter { pin in
            !here.contains(pin.id) && !Self.ids(of: pin, in: jid).contains(where: ids.contains)
        }
    }
}
