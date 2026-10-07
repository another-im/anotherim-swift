import Foundation

/// The title of a pushed message (GROUPCHATS-SPEC.md §3.6): the sender as
/// the push names them, or, for a group, "nick · group" when the sender is
/// an occupant of a room the account keeps (`room@service/nick`). A server
/// may put a contact's full JID there too, so only a known room counts.
enum AppPushTitle {
    static func title(forSender sender: String, isRoom: (String) -> Bool) -> String {
        let trimmed = sender.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let slash = trimmed.firstIndex(of: "/"), trimmed[..<slash].contains("@"), isRoom(String(trimmed[..<slash])) else {
            return trimmed
        }
        let nick = String(trimmed[trimmed.index(after: slash)...])
        let room = String(trimmed[..<slash])
        let name = room.split(separator: "@", maxSplits: 1).first.map(String.init) ?? room
        return nick.isEmpty ? name : "\(nick) · \(name)"
    }
}
