import SwiftfulRouting
import SwiftUI

// MARK: - Targets
/// One row of the forward picker.
struct ForwardTarget: Identifiable, Equatable, Sendable {
    enum Section: Sendable {
        /// Saved messages, then the conversations and the rooms.
        case chats
        /// The address book's people with no conversation yet.
        case contacts
    }

    let jid: String
    let name: String
    let isRoom: Bool
    let isSelf: Bool
    let section: Section

    var id: String { jid }
}

/// What the forward picker lists, after anotherim-js chat-picker.ts
/// `rows()` in its forward mode: under Chats the chat with ourselves first,
/// then the conversations and the rooms (left ones too) in the chat list's
/// order; under Contacts the people with no conversation yet, by name. The
/// chat the messages are in is left out, and so are a secret chat (it
/// carries words only and refuses a forward), a blocked contact and a
/// closed room.
enum ForwardTargets {
    static func rows(_ entries: [ChatEntry], owner: BareJID, source: String) -> [ForwardTarget] {
        let own = owner.rawValue
        let isSelf = { (entry: ChatEntry) in entry.selfChat || entry.jid.lowercased() == own }
        let usable = entries.filter { entry in
            !entry.jid.isEmpty && entry.jid != source && !entry.blocked && !["secret", "mtproto"].contains(entry.kind)
        }
        var out: [ForwardTarget] = []
        if source.lowercased() != own {
            let jid = usable.first(where: isSelf)?.jid ?? own
            out.append(ForwardTarget(jid: jid, name: String(localized: .chatsListSelfNotes), isRoom: false, isSelf: true, section: .chats))
        }
        let others = usable.filter { !isSelf($0) }
        let chats = others
            .filter { $0.isRoom ? !$0.closed : ChatsListViewModel.isListed($0) }
            .sorted(by: ChatsListViewModel.precedes)
        out += chats.map { target($0, section: .chats) }
        let listed = Set(chats.map(\.jid))
        out += others
            .filter { !$0.isRoom && !listed.contains($0.jid) }
            .map { target($0, section: .contacts) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return out
    }

    /// The rows whose name or address holds the words, in their order.
    static func filter(_ rows: [ForwardTarget], query: String) -> [ForwardTarget] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return rows }
        return rows.filter { $0.name.lowercased().contains(needle) || $0.jid.lowercased().contains(needle) }
    }

    /// Whether a forward of `messages` carries something encrypted, so a
    /// chat that sends in the clear is marked in the picker.
    static func carriesEncryption(_ messages: [TackyMessage]) -> Bool {
        messages.contains { !$0.retracted && $0.encryption == "omemo" }
    }

    /// The picked rows in the list's order, whatever order they were ticked in.
    static func picked(_ jids: Set<String>, in rows: [ForwardTarget]) -> [ForwardTarget] {
        rows.filter { jids.contains($0.jid) }
    }

    private static func target(_ entry: ChatEntry, section: ForwardTarget.Section) -> ForwardTarget {
        let name = entry.name.isEmpty ? ((try? BareJID(chat: entry.jid))?.localpart ?? entry.bareJID) : entry.name
        return ForwardTarget(jid: entry.jid, name: name, isRoom: entry.isRoom, isSelf: false, section: section)
    }
}

// MARK: - Pending forward
/// A forward to one chat, waiting over its composer for a comment
/// (anotherim-js state/forward.ts `PendingForward`, Telegram's way): the
/// bar names who wrote the messages and shows a line of them; Send sends
/// the field's words first, if any, then the forwards; the cross drops it.
struct ChatPendingForward: Equatable {
    /// The chat the messages are in, on the same account.
    let sourceChat: String
    /// Their stamps, oldest first.
    let timestamps: [Int64]
    /// Their row ids (Message.id), in the same order: what `message forward` names them by.
    let ids: [String]
    /// Who wrote them, one name or several joined.
    let author: String
    /// One message's words; "3 messages" for several.
    let body: String
    /// The first message's files, for the bar's picture.
    let attachments: [TackyAttachment]

    /// `messages` from `sourceChat`, named by `author` (the chat's own
    /// naming of a row's sender).
    init?(_ messages: [TackyMessage], sourceChat: String, author: (TackyMessage) -> String) {
        let kept = messages.filter { !$0.retracted }.sorted { $0.timestamp < $1.timestamp }
        guard let first = kept.first else { return nil }
        self.sourceChat = sourceChat
        timestamps = kept.map(\.timestamp)
        ids = kept.map(\.rowID)
        var names: [String] = []
        for message in kept {
            let name = author(message)
            if !name.isEmpty, !names.contains(name) { names.append(name) }
        }
        self.author = names.joined(separator: ", ")
        body = kept.count == 1
            ? first.body
            : String(localized: "Chat.forward.count", defaultValue: "\(kept.count) messages")
        attachments = kept.first(where: { !$0.attachments.isEmpty })?.attachments ?? []
    }
}

// MARK: - Picker
