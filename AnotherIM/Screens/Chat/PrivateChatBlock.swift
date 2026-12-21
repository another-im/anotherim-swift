import Foundation

/// Block in a room's private chat (`room@service/nick`), three at once: the person hidden in the room by their
/// occupant id, else their real JID (`ChatHiddenSenders`), which a nick change does not move; their real JID on the
/// account's block list where the room shows it; and the chat's own address on it only where the room names them by
/// neither, so no nick left on the list blocks whoever takes it next. Unblock takes all three away.
enum PrivateChatBlock {
    /// The person a private chat is with, as the room shows them now; by the nick alone when they are not in it.
    static func person(nick: String, occupant: TackyTypes.Occupant?) -> ChatHiddenSenders.Sender {
        let jid = occupant?.jid.map { RoomAddress.room($0) } ?? ""
        return ChatHiddenSenders.Sender(occupantID: occupant?.occupantId ?? "", jid: jid, nick: nick)
    }

    /// Whether the chat reads blocked: its address or their real JID on the block list, or they are hidden in the
    /// room; one not in the room now (`present` false) by the nick their hiding last saw.
    static func isBlocked(
        chat: String,
        person: ChatHiddenSenders.Sender,
        present: Bool,
        blocked: Set<String>,
        hidden: [(key: String, value: TackySyncCache.Value)]
    ) -> Bool {
        if blocked.contains(chat.lowercased()) { return true }
        if !person.jid.isEmpty, blocked.contains(person.jid.lowercased()) { return true }
        return !named(hidden, chat: chat, person: person, present: present).isEmpty
    }

    /// Whether the chat reads blocked, by whoever holds its nick in the room now.
    static func blocks(api: TackyAPI, acc: String, chat: String, blocked: Set<String>) async -> Bool {
        let room = RoomAddress.room(chat)
        let nick = nickOf(chat)
        let hidden = api.sync.entries(acc, prefix: ChatHiddenSenders.prefix(room))
        guard !hidden.isEmpty else { return isBlocked(chat: chat, person: person(nick: nick, occupant: nil), present: false, blocked: blocked, hidden: []) }
        let occupant = try? await api.mucOccupants(acc, jid: room).first { $0.nick == nick }
        return isBlocked(chat: chat, person: person(nick: nick, occupant: occupant), present: occupant != nil, blocked: blocked, hidden: hidden)
    }

    /// The room's keys that hide the person
    static func named(
        _ hidden: [(key: String, value: TackySyncCache.Value)],
        chat: String,
        person: ChatHiddenSenders.Sender,
        present: Bool
    ) -> [(key: String, value: TackySyncCache.Value)] {
        let room = RoomAddress.room(chat)
        if present {
            return hidden.filter { ChatHiddenSenders.hidden([$0.key], room: room, sender: person) }
        }
        return hidden.filter { !person.nick.isEmpty && ChatHiddenSenders.nick(ofValue: $0.value.value) == person.nick }
    }

    static func block(api: TackyAPI, acc: String, chat: String) async throws {
        let room = RoomAddress.room(chat)
        let nick = nickOf(chat)
        let occupant = try? await api.mucOccupants(acc, jid: room).first { $0.nick == nick }
        let person = person(nick: nick, occupant: occupant)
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
    static func unblock(api: TackyAPI, acc: String, chat: String) async throws {
        let room = RoomAddress.room(chat)
        let nick = nickOf(chat)
        let occupant = try? await api.mucOccupants(acc, jid: room).first { $0.nick == nick }
        let person = person(nick: nick, occupant: occupant)
        await api.syncEnsureLoaded(acc)
        let keys = named(api.sync.entries(acc, prefix: ChatHiddenSenders.prefix(room)), chat: chat, person: person, present: occupant != nil)
        for key in keys {
            try await api.syncDelete(acc, key: key.key)
        }
        let blocked = Set(((try? await api.blockingList(acc)) ?? []).map { $0.lowercased() })
        let named = [chat, person.jid] + keys.map { "\(room)/\(ChatHiddenSenders.nick(ofValue: $0.value.value))" }
        let jids = Array(Set(named.filter { !$0.isEmpty && blocked.contains($0.lowercased()) }))
        if !jids.isEmpty { try await api.unblock(acc, jids: jids) }
    }

    private static func nickOf(_ chat: String) -> String {
        guard let slash = chat.firstIndex(of: "/") else { return "" }
        return String(chat[chat.index(after: slash)...])
    }
}
