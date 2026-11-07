import Foundation

/// How a XEP-0045 room is addressed (GROUPCHATS-SPEC.md §1): the room itself
/// is `room@service`, its history is the chat `room@service?join`, an
/// occupant is `room@service/nick`. Everything here is plain string work, so
/// the rules are one place and tested on their own.
enum RoomAddress {
    static let joinSuffix = "?join"

    /// The room's bare JID, lowercased, from a room, its chat or an occupant JID.
    static func room(_ jid: String) -> String {
        let bare = ChatEntry.stripJoin(jid.trimmingCharacters(in: .whitespacesAndNewlines))
        let withoutNick = bare.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? bare
        return withoutNick.lowercased()
    }

    /// Whether two chat JIDs name the same conversation: a room's chat with
    /// or without `?join`, a contact's in any case. An occupant (`room/nick`,
    /// a private message) is a conversation of its own.
    static func sameChat(_ lhs: String, _ rhs: String) -> Bool {
        let left = ChatEntry.stripJoin(lhs.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        let right = ChatEntry.stripJoin(rhs.trimmingCharacters(in: .whitespacesAndNewlines)).lowercased()
        return !left.isEmpty && left == right
    }

    /// The chat a room's history is kept under: `room@service?join`.
    static func chat(_ room: String) -> String {
        Self.room(room) + joinSuffix
    }

    /// The nick of an occupant JID (everything after the first `/`); `nil` for a bare JID.
    static func nick(ofOccupant jid: String) -> String? {
        guard let slash = jid.firstIndex(of: "/") else { return nil }
        let nick = String(jid[jid.index(after: slash)...])
        return nick.isEmpty ? nil : nick
    }

    /// RFC 7622's localpart, as far as a room name goes: not empty, no
    /// whitespace or `" & ' / : < > @`, at most 1023 bytes.
    static func isValidLocalpart(_ localpart: String) -> Bool {
        guard !localpart.isEmpty, localpart.utf8.count <= 1023 else { return false }
        let forbidden = CharacterSet(charactersIn: "\"&'/:<>@").union(.whitespacesAndNewlines).union(.controlCharacters)
        return localpart.unicodeScalars.allSatisfy { !forbidden.contains($0) }
    }

    /// A localpart nobody will guess: `length` characters of RFC 4648's
    /// base32 alphabet, lowercased.
    static func randomLocalpart<Generator: RandomNumberGenerator>(length: Int = 12, using generator: inout Generator) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyz234567")
        return String((0 ..< max(1, length)).map { _ in alphabet[Int.random(in: 0 ..< alphabet.count, using: &generator)] })
    }

    static func randomLocalpart(length: Int = 12) -> String {
        var generator = SystemRandomNumberGenerator()
        return randomLocalpart(length: length, using: &generator)
    }
}
