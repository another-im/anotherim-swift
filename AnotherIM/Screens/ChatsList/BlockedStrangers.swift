import Foundation

/// A stranger whose one-to-one messages libtacky dropped, coalesced.
struct BlockedSender: Identifiable, Equatable, Sendable {
    let jid: BareJID
    var first: Date
    var last: Date
    /// How many were dropped since the notice was last dismissed.
    var count: Int

    var id: BareJID { jid }
}

/// The strangers who wrote while "Messages from strangers" is off (anotherim-js
/// state/blocked-strangers.ts): libtacky drops their one-to-one messages unread and
/// tells `message <Blocked>` with reason `stranger`. Each sender is one notice over
/// the chat list, with Add contact and Dismiss (gone until they write again).
/// Kept per account in memory only; a sender added to the roster some other way is
/// settled too. At most `limit` an account: past it the one quiet the longest goes.
struct BlockedStrangers: Equatable {
    static let limit = 50
    /// How many show before "Show more", so a spam wave cannot push the chats off the screen.
    static let shown = 3

    private(set) var senders: [BareJID: [BlockedSender]] = [:]

    func rows(_ account: BareJID) -> [BlockedSender] {
        senders[account] ?? []
    }

    mutating func add(_ jid: BareJID, account: BareJID, at now: Date = Date()) {
        var list = senders[account] ?? []
        if let index = list.firstIndex(where: { $0.jid == jid }) {
            list[index].last = now
            list[index].count += 1
        } else {
            list.append(BlockedSender(jid: jid, first: now, last: now, count: 1))
        }
        if list.count > Self.limit,
           let quiet = list.filter({ $0.jid != jid }).min(by: { $0.last < $1.last }) {
            list.removeAll { $0.jid == quiet.jid }
        }
        senders[account] = list
    }

    mutating func dismiss(_ jid: BareJID, account: BareJID) {
        senders[account]?.removeAll { $0.jid == jid }
        if senders[account]?.isEmpty == true { senders[account] = nil }
    }

    mutating func drop(_ account: BareJID) {
        senders[account] = nil
    }

    // the notice's words

    static func wrote(_ name: String) -> String {
        String(localized: "ChatsList.strangers.wrote", defaultValue: "\(name) wrote to you")
    }

    static var why: String { String(localized: "ChatsList.strangers.why", defaultValue: "Messages from people not in your contacts are off") }
    static var dismissTitle: String { String(localized: "ChatsList.strangers.dismiss", defaultValue: "Dismiss") }
    static var addTitle: String { String(localized: "ChatsList.strangers.add", defaultValue: "Add") }
    static var addLabel: String { String(localized: "ChatsList.strangers.addContact", defaultValue: "Add contact") }
    static var moreTitle: String { String(localized: "ChatsList.strangers.more", defaultValue: "Show more") }
    static var fewerTitle: String { String(localized: "ChatsList.strangers.fewer", defaultValue: "Show fewer") }
}
