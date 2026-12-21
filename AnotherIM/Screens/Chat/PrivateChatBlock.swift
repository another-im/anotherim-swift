import Foundation

/// Block in a room's private chat (`room@service/nick`), three at once: the person hidden in the room by their
/// occupant id, else their real JID (`ChatHiddenSenders`), which a nick change does not move; their real JID on the
/// account's block list where the room shows it; and the chat's own address on it only where the room names them by
/// neither, so no nick left on the list blocks whoever takes it next. Unblock takes all three away.
enum PrivateChatBlock {
    /// The person a private chat is with, as the room shows them now; when they are not in it, by the occupant id
    /// their last message came with (`lastID`), else by the nick alone.
    static func person(nick: String, occupant: TackyTypes.Occupant?, lastID: String = "") -> ChatHiddenSenders.Sender {
        let jid = occupant?.jid.map { RoomAddress.room($0) } ?? ""
        return ChatHiddenSenders.Sender(occupantID: occupant == nil ? lastID : occupant?.occupantId ?? "", jid: jid, nick: nick)
    }

    /// Whether the chat reads blocked: its address or their real JID on the block list, or they are hidden in the
    /// room; one known by the nick alone, by the nick their hiding last saw.
    static func isBlocked(
        chat: String,
        person: ChatHiddenSenders.Sender,
        blocked: Set<String>,
        hidden: [(key: String, value: TackySyncCache.Value)]
    ) -> Bool {
        if blocked.contains(BlockedEntry.folded(chat)) { return true }
        if !person.jid.isEmpty, blocked.contains(person.jid.lowercased()) { return true }
        return !named(hidden, chat: chat, person: person).isEmpty
    }

    /// Whether a message into the chat is from someone blocked: by the occupant id it came with, since a new nick may
    /// reach us after it, else by whoever holds the chat's nick now.
    static func blocks(api: TackyAPI, acc: String, chat: String, occupantID: String, blocked: Set<String>) async -> Bool {
        let hidden = api.sync.entries(acc, prefix: ChatHiddenSenders.prefix(RoomAddress.room(chat)))
        var occupant: TackyTypes.Occupant?
        if !hidden.isEmpty || !blocked.isEmpty { occupant = await holder(api: api, acc: acc, chat: chat, occupantID: occupantID) }
        return isBlocked(chat: chat, person: person(nick: nickOf(chat), occupant: occupant, lastID: occupantID), blocked: blocked, hidden: hidden)
    }

    /// The room's keys that hide the person
    static func named(
        _ hidden: [(key: String, value: TackySyncCache.Value)],
        chat: String,
        person: ChatHiddenSenders.Sender
    ) -> [(key: String, value: TackySyncCache.Value)] {
        let room = RoomAddress.room(chat)
        if !person.occupantID.isEmpty || !person.jid.isEmpty {
            return hidden.filter { ChatHiddenSenders.hidden([$0.key], room: room, sender: person) }
        }
        return hidden.filter { !person.nick.isEmpty && ChatHiddenSenders.nick(ofValue: $0.value.value) == person.nick }
    }

    static func block(api: TackyAPI, acc: String, chat: String, lastID: String) async throws {
        let room = RoomAddress.room(chat)
        let nick = nickOf(chat)
        let person = await person(nick: nick, occupant: holder(api: api, acc: acc, chat: chat), lastID: lastID)
        if let key = ChatHiddenSenders.keys(room: room, sender: person).first, !key.contains("/nick:") {
            await api.syncEnsureLoaded(acc)
            if api.sync.value(acc, key) == nil {
                try await api.syncSet(acc, key: key, value: ChatHiddenSenders.value(nick: nick))
            }
        }
        var jids: [String] = []
        if !person.jid.isEmpty, person.jid != acc.lowercased() { jids.append(person.jid) }
        if person.occupantID.isEmpty, person.jid.isEmpty { jids.append(chat) }
        if !jids.isEmpty { try await api.block(acc, jids: jids) }
    }

    /// Every key and entry that reads the chat blocked goes, and the address of a nick their hiding last saw
    static func unblock(api: TackyAPI, acc: String, chat: String, lastID: String) async throws {
        let room = RoomAddress.room(chat)
        let person = await person(nick: nickOf(chat), occupant: holder(api: api, acc: acc, chat: chat), lastID: lastID)
        await api.syncEnsureLoaded(acc)
        let keys = named(api.sync.entries(acc, prefix: ChatHiddenSenders.prefix(room)), chat: chat, person: person)
        for key in keys {
            try await api.syncDelete(acc, key: key.key)
        }
        let blocked = Set(((try? await api.blockingList(acc)) ?? []).map(BlockedEntry.folded))
        let named = [chat, person.jid] + keys.map { "\(room)/\(ChatHiddenSenders.nick(ofValue: $0.value.value))" }
        let jids = Array(Set(named.filter { !$0.isEmpty && blocked.contains(BlockedEntry.folded($0)) }))
        if !jids.isEmpty { try await api.unblock(acc, jids: jids) }
    }

    /// The room's occupant by the id, without one who holds the chat's nick now.
    private static func holder(api: TackyAPI, acc: String, chat: String, occupantID: String = "") async -> TackyTypes.Occupant? {
        let nick = nickOf(chat)
        return try? await api.mucOccupants(acc, jid: RoomAddress.room(chat)).first {
            occupantID.isEmpty ? $0.nick == nick : $0.occupantId == occupantID
        }
    }

    private static func nickOf(_ chat: String) -> String {
        guard let slash = chat.firstIndex(of: "/") else { return "" }
        return String(chat[chat.index(after: slash)...])
    }
}
