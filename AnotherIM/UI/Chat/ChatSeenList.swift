import SwiftUI

/// Who saw our message, opened in its own menu from the views line, the actions making way, as Telegram's seen-by list
/// (ReactionListContextMenuContent): the menu's back line with "N views", tabs by reaction where there are many, and
/// a line a person, their picture, their name in their room colour, under it a read mark and when they read, and
/// their reactions at the trailing edge; who reacted first, then who only read. One who reacted with no read marker,
/// or read at no known time, has no second line. A long list scrolls in the panel. In a room a line closes the menu
/// and opens the person's card; a 1:1 chat's one line, the peer, opens nothing.
struct ChatSeenList: View {
    let seen: ChatSeenBy
    @ObservedObject var authors: RoomAuthorsModel
    let avatars: AvatarService
    let owner: BareJID
    /// a room's line: the person's card, once the menu is gone; nil in a 1:1 chat
    let onOpen: ((ChatRoomReader) -> Void)?
    /// the back line: the actions again
    let onBack: () -> Void

    @Environment(\.kitMenuDismiss) private var dismiss
    @Environment(\.kitMenuLater) private var later
    /// the tab's reaction; nil for all
    @State private var tab: String?
    @State private var hovered: String?
    @State private var listHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            back
            KitMenuSeparator()
            let tabs = Self.tabs(seen)
            if !tabs.isEmpty {
                ChatSeenTabs(tabs: tabs, selected: $tab)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Self.shown(seen, tab: tab)) { entry in
                        line(entry)
                    }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
            }
            .frame(height: min(listHeight, SharedStyle.Size.seenList))
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var back: some View {
        Button(action: onBack) {
            HStack(spacing: SharedStyle.Space.x8) {
                Image(systemName: "chevron.left")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                Text(seen.views)
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .padding(.horizontal, SharedStyle.Space.x20)
            .frame(minHeight: SharedStyle.Size.menuRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(KitMenuRowStyle(isLit: hovered == "back"))
        .onHover { hovered = $0 ? "back" : nil }
        .accessibilityLabel(String(localized: "Kit.back", defaultValue: "Back"))
    }

    @ViewBuilder
    private func line(_ entry: ChatSeenEntry) -> some View {
        let row = ChatSeenRow(
            entry: entry,
            time: entry.didRead ? Self.readTime(of: entry.reader) : nil,
            nameColor: authors.color(forNick: entry.reader.nick) ?? SharedStyle.Colors.Text.main
        ) {
            ChatSeenFace(reader: entry.reader, authors: authors, avatars: avatars, owner: owner)
        }
        .accessibilityLabel(Self.spoken(entry))
        if let onOpen {
            Button {
                dismiss()
                later { onOpen(entry.reader) }
            } label: {
                row
            }
            .buttonStyle(KitMenuRowStyle(isLit: hovered == entry.id))
            .onHover { hovered = $0 ? entry.id : (hovered == entry.id ? nil : hovered) }
            .accessibilityAddTraits(.isButton)
        } else {
            row
        }
    }

    /// The tabs over the list: all, then each reaction by how many gave it, with Telegram's rule (more than one kind,
    /// more than ten reactions); none else.
    static func tabs(_ seen: ChatSeenBy) -> [ChatSeenTab] {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for entry in seen.entries {
            for emoji in entry.reactions {
                if counts[emoji] == nil { order.append(emoji) }
                counts[emoji, default: 0] += 1
            }
        }
        let total = counts.values.reduce(0, +)
        guard counts.count > 1, total > 10 else { return [] }
        // most given first, an even count in the order the reactions first came
        let kinds = order.enumerated()
            .map { (offset: $0.offset, tab: ChatSeenTab(emoji: $0.element, count: counts[$0.element] ?? 0)) }
            .sorted { $0.tab.count != $1.tab.count ? $0.tab.count > $1.tab.count : $0.offset < $1.offset }
            .map(\.tab)
        return [ChatSeenTab(emoji: nil, count: seen.count)] + kinds
    }

    /// The people a tab shows: all, or who gave its reaction.
    static func shown(_ seen: ChatSeenBy, tab: String?) -> [ChatSeenEntry] {
        guard let tab else { return seen.entries }
        return seen.entries.filter { $0.reactions.contains(tab) }
    }

    /// "Ann, read today at 14:05, 👍": the name, when they read, their reactions and whether one came in the clear.
    static func spoken(_ entry: ChatSeenEntry) -> String {
        var parts = [entry.reader.name]
        if entry.didRead, let time = readTime(of: entry.reader) {
            parts.append(String(localized: "Chat.message.readAt", defaultValue: "read \(time)"))
        }
        parts += entry.reactions
        return ChatReactionKind.spoken(parts.joined(separator: ", "), unsealed: entry.isUnsealed)
    }

    /// When they read: the time today, else the chat list's day and the
    /// time ("Yesterday, 14:05", "Mon, 14:05", "03.11, 14:05"); `nil` with
    /// no time known (`read_at` 0).
    static func readTime(of reader: ChatRoomReader, now: Date = .now) -> String? {
        guard let date = reader.readDate else { return nil }
        let time = ChatDateFormatting.timeOfDayFormatter.string(from: date)
        if ChatDateFormatting.autoupdatingCalendar.isDateInToday(date) { return time }
        return "\(date.chatListDateString(referenceDate: now)), \(time)"
    }

    /// Which card a reader's line opens (room-views.ts `readerItems`): by the nick while they are in the room
    /// (`present`), else by the real JID, else by the nick the card says is gone.
    static func card(for reader: ChatRoomReader, present: Bool) -> (nick: String, memberJID: String?) {
        let jid = reader.realJid.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        if !reader.nick.isEmpty, present || jid.isEmpty {
            return (reader.nick, nil)
        }
        return ("", jid.isEmpty ? nil : jid)
    }
}

/// One of the tabs over the seen list: all (`emoji` nil) or one reaction, and how many.
struct ChatSeenTab: Equatable, Identifiable {
    let emoji: String?
    let count: Int

    var id: String { emoji ?? "" }
}

/// The tabs, Telegram's: the reaction (a heart for all) and its count, the chosen one on a capsule of the menu's
/// separator colour; a row of them scrolls sideways.
struct ChatSeenTabs: View {
    let tabs: [ChatSeenTab]
    @Binding var selected: String?

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 0) {
                ForEach(tabs) { tab in
                    Button {
                        selected = tab.emoji
                    } label: {
                        HStack(spacing: SharedStyle.Space.x4) {
                            if let emoji = tab.emoji {
                                Text(emoji)
                                    .font(SharedStyle.Fonts.body)
                            } else {
                                Image(systemName: "heart")
                                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                            }
                            Text(tab.count.formatted())
                                .font(SharedStyle.Fonts.caption.weight(.medium))
                                .monospacedDigit()
                        }
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .padding(.horizontal, SharedStyle.Space.x12)
                        .frame(minHeight: SharedStyle.Size.menuRow - SharedStyle.Space.x12)
                        .background(selected == tab.emoji ? SharedStyle.Colors.Shape.separator : .clear, in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(tab.emoji.map { "\($0) \(tab.count)" } ?? String(localized: "Chat.message.seen.all", defaultValue: "All \(tab.count)"))
                    .accessibilityAddTraits(selected == tab.emoji ? .isSelected : [])
                }
            }
            .padding(.horizontal, SharedStyle.Space.x12)
        }
        .frame(minHeight: SharedStyle.Size.menuRow)
    }
}

/// A person's picture in the seen list: theirs where the real JID is known, else the room's letters for the nick.
struct ChatSeenFace: View {
    let reader: ChatRoomReader
    let authors: RoomAuthorsModel
    let avatars: AvatarService
    let owner: BareJID

    var body: some View {
        if let jid = ChatReaderFace.realJID(of: reader, authors: authors) {
            KitAvatar(avatars: avatars, jid: jid, account: owner, size: .extraSmall, name: reader.name)
        } else if let key = authors.letterKey(forNick: reader.nick.isEmpty ? reader.name : reader.nick) {
            SharedAvatarView(iconType: .charCircle(key), iconSize: .extraSmall, letterSource: reader.name)
        }
    }
}

/// One person's line, the menu's measure: the picture, the name, under it the read mark (the bubble's own double
/// check) and the time, the reactions at the trailing edge.
struct ChatSeenRow<Face: View>: View {
    let entry: ChatSeenEntry
    /// when they read; `nil` for one with no read marker or no time known, and then there is no second line
    let time: String?
    let nameColor: Color
    @ViewBuilder var face: () -> Face

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            face()
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.reader.name)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(nameColor)
                if let time {
                    HStack(spacing: SharedStyle.Space.x4) {
                        SharedMessageDeliveryIndicator(delivery: .read)
                        Text(time)
                            .font(SharedStyle.Fonts.footnote)
                    }
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            ChatSeenReactions(emojis: entry.reactions, isUnsealed: entry.isUnsealed)
        }
        .padding(.horizontal, SharedStyle.Space.x20)
        .padding(.vertical, SharedStyle.Space.x4)
        .frame(minHeight: SharedStyle.Size.menuRow)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }
}

/// A person's reactions at the line's trailing edge, the size of the menu's quick reactions' neighbours (Telegram's
/// 22 pt); the few the line holds, the rest as "+N"; an open lock before them where one came in the clear.
struct ChatSeenReactions: View {
    static let shown = 3

    let emojis: [String]
    let isUnsealed: Bool

    var body: some View {
        if !emojis.isEmpty {
            HStack(spacing: SharedStyle.Space.x2) {
                if isUnsealed { ChatUnsealedLock() }
                ForEach(emojis.prefix(emojis.count > Self.shown ? Self.shown - 1 : Self.shown), id: \.self) { emoji in
                    Text(emoji)
                        .font(SharedStyle.Fonts.glyph)
                }
                if emojis.count > Self.shown {
                    Text(verbatim: "+\(emojis.count - Self.shown + 1)")
                        .font(SharedStyle.Fonts.footnote)
                        .monospacedDigit()
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .fixedSize()
        }
    }
}
