import SwiftUI

/// "Read by N people" (room-views.ts `openReaders`), from a message menu's views line: a row a reader, their
/// picture, their name in their room colour, the real address where the room shows it, and when they read. In a
/// room a row opens their card over the list; a 1:1 chat's one row, the peer, opens nothing.
struct ChatReadersPage: View {
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @EnvironmentObject private var env: AppEnvironment
    /// the room; nil in a 1:1 chat
    let room: RoomViewModel?
    let owner: BareJID
    @ObservedObject private var authors: RoomAuthorsModel
    let readBy: ChatReadBy
    /// "@nick" into the chat's field, from a card opened here
    var onMention: ((String) -> Void)?

    init(room: RoomViewModel?, owner: BareJID, readBy: ChatReadBy, onMention: ((String) -> Void)? = nil) {
        self.room = room
        self.owner = owner
        _authors = ObservedObject(wrappedValue: room?.authors ?? RoomAuthorsModel.none)
        self.readBy = readBy
        self.onMention = onMention
    }

    var body: some View {
        KitList {
            ForEach(readBy.readers, id: \.reader) { reader in
                if let room {
                    KitNavigationRow { open(reader, in: room) } label: { row(reader) }
                } else {
                    row(reader)
                }
            }
        }
        .listStyle(.plain)
        .kitPageChrome(readBy.title)
    }

    private func row(_ reader: ChatRoomReader) -> some View {
        KitRow(
            title: reader.name,
            subtitle: room != nil ? Self.subtitle(of: reader) : nil,
            value: Self.readTime(of: reader),
            titleColor: authors.color(forNick: reader.nick) ?? SharedStyle.Colors.Text.main
        ) {
            face(reader)
        } trailing: {
            EmptyView()
        }
        .lineLimit(1)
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

    /// The real JID under the name, where the room shows it and it is not the name itself.
    static func subtitle(of reader: ChatRoomReader) -> String? {
        reader.realJid.isEmpty || reader.realJid == reader.name ? nil : reader.realJid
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
