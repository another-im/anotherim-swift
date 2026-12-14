import SwiftUI

/// "Read by N people" (room-views.ts `openReaders`), from a message menu's views line, laid out as Telegram's seen-by
/// list (ReactionListContextMenuContent): a row a person, their picture, their name in their room colour, under it a
/// read mark and when they read, and their reactions at the trailing edge; who reacted first, then who only read. One
/// who reacted with no read marker, or read at no known time, has no second line. In a room a row opens their card over the list; a 1:1 chat's
/// one row, the peer, opens nothing.
struct ChatReadersPage: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var env: AppEnvironment
    /// the room; nil in a 1:1 chat
    let room: RoomViewModel?
    let owner: BareJID
    @ObservedObject private var authors: RoomAuthorsModel
    let seen: ChatSeenBy
    /// "@nick" into the chat's field, from a card opened here
    var onMention: ((String) -> Void)?

    init(room: RoomViewModel?, owner: BareJID, seen: ChatSeenBy, onMention: ((String) -> Void)? = nil) {
        self.room = room
        self.owner = owner
        _authors = ObservedObject(wrappedValue: room?.authors ?? RoomAuthorsModel.none)
        self.seen = seen
        self.onMention = onMention
    }

    var body: some View {
        Group {
            if seen.isEmpty {
                KitEmptyState(
                    title: String(localized: "Chat.message.readBy.none", defaultValue: "Nobody has seen it yet"),
                    systemImage: "checkmark.circle"
                )
            } else {
                KitList {
                    ForEach(seen.entries) { entry in
                        if let room {
                            KitNavigationRow { open(entry.reader, in: room) } label: { row(entry) }
                        } else {
                            row(entry)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .kitPageChrome(seen.isEmpty ? String(localized: "Chat.message.readers", defaultValue: "Readers") : seen.title)
    }

    private func row(_ entry: ChatSeenEntry) -> some View {
        ChatSeenRow(
            entry: entry,
            time: entry.didRead ? Self.readTime(of: entry.reader) : nil,
            nameColor: authors.color(forNick: entry.reader.nick) ?? SharedStyle.Colors.Text.main
        ) {
            face(entry.reader)
        }
        .accessibilityLabel(Self.spoken(entry))
        .accessibilityAddTraits(room == nil ? [] : .isButton)
    }

    @ViewBuilder
    private func face(_ reader: ChatRoomReader) -> some View {
        if let jid = ChatReaderFace.realJID(of: reader, authors: authors) {
            KitAvatar(avatars: env.avatars, jid: jid, account: owner, size: .small, name: reader.name)
        } else if let key = authors.letterKey(forNick: reader.nick.isEmpty ? reader.name : reader.nick) {
            SharedAvatarView(iconType: .charCircle(key), iconSize: .small, letterSource: reader.name)
        }
    }

    /// "Ann, read today at 14:05, 👍": the name, when they read, their reactions.
    static func spoken(_ entry: ChatSeenEntry) -> String {
        var parts = [entry.reader.name]
        if entry.didRead, let time = readTime(of: entry.reader) {
            parts.append(String(localized: "Chat.message.readAt", defaultValue: "read \(time)"))
        }
        parts += entry.reactions
        return parts.joined(separator: ", ")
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

    /// Their card, pushed in the modal (room-views.ts `readerItems`): by
    /// the nick while they are in, else by the real JID, else by the nick
    /// the card says is gone.
    private func open(_ reader: ChatRoomReader, in room: RoomViewModel) {
        let card = Self.card(for: reader, present: room.memberRows.contains { $0.occupant?.nick == reader.nick && !reader.nick.isEmpty })
        router.showModal(in: modal) { [room, onMention] in
            RoomMemberCard(room: room, nick: card.nick, memberJID: card.memberJID, onMention: onMention)
        }
    }

    /// Which card a reader's row opens: `present` says their nick is in the room now.
    static func card(for reader: ChatRoomReader, present: Bool) -> (nick: String, memberJID: String?) {
        let jid = reader.realJid.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        if !reader.nick.isEmpty, present || jid.isEmpty {
            return (reader.nick, nil)
        }
        return ("", jid.isEmpty ? nil : jid)
    }
}

/// One person's row, `KitRow`'s measure: the picture, the name, under it the read mark (the bubble's own double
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
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(entry.reader.name)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(nameColor)
                if let time {
                    HStack(spacing: SharedStyle.Space.x4) {
                        SharedMessageDeliveryIndicator(delivery: .read)
                        Text(time)
                            .font(SharedStyle.Fonts.subheadline)
                    }
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .lineLimit(1)
            .layoutPriority(1)
            Spacer(minLength: 0)
            ChatSeenReactions(emojis: entry.reactions)
        }
        .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }
}

/// A person's reactions at the row's trailing edge, the size of a row's glyph (Telegram's 22 pt); the few the row
/// holds, the rest as "+N".
struct ChatSeenReactions: View {
    static let shown = 3

    let emojis: [String]

    var body: some View {
        if !emojis.isEmpty {
            HStack(spacing: SharedStyle.Space.x4) {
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
