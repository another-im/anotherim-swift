import SwiftUI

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
}

/// The card over an account's chats: one quiet row per sender, "<name> wrote to you"
/// and why nothing arrived, with Dismiss and Add contact; the first `shown` until
/// "Show more".
struct BlockedStrangersCard: View {
    let avatars: AvatarService
    let account: BareJID
    let senders: [BlockedSender]
    let name: (BareJID) -> String
    let onDismiss: (BareJID) -> Void
    let onAdd: (BareJID) -> Void

    @State private var unfolded = false

    var body: some View {
        if !senders.isEmpty {
            let folded = !unfolded && senders.count > BlockedStrangers.shown
            VStack(spacing: 0) {
                ForEach(folded ? Array(senders.prefix(BlockedStrangers.shown)) : senders) { sender in
                    row(sender)
                }
                if senders.count > BlockedStrangers.shown {
                    Button(folded
                        ? String(localized: "ChatsList.strangers.more", defaultValue: "Show more")
                        : String(localized: "ChatsList.strangers.fewer", defaultValue: "Show fewer")) {
                        unfolded.toggle()
                    }
                    .font(SharedStyle.Fonts.subheadline)
                    .padding(.vertical, SharedStyle.Space.x8)
                }
            }
        }
    }

    private func row(_ sender: BlockedSender) -> some View {
        let shownName = name(sender.jid)
        return HStack(spacing: SharedStyle.Space.x12) {
            PeerAvatarView(avatars: avatars, jid: sender.jid, account: account, iconSize: .small, letterSource: shownName)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(String(localized: "ChatsList.strangers.wrote", defaultValue: "\(shownName) wrote to you"))
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(String(localized: "ChatsList.strangers.why", defaultValue: "Messages from people not in your contacts are off"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(String(localized: "ChatsList.strangers.dismiss", defaultValue: "Dismiss")) { onDismiss(sender.jid) }
                .buttonStyle(.bordered)
            Button(String(localized: "ChatsList.strangers.add", defaultValue: "Add")) { onAdd(sender.jid) }
                .buttonStyle(.borderedProminent)
                .accessibilityLabel(String(localized: "ChatsList.strangers.addContact", defaultValue: "Add contact"))
        }
        .controlSize(.small)
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x8)
        .accessibilityIdentifier("chatsList.stranger")
    }
}
