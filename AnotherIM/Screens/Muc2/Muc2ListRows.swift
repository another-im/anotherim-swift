import SwiftUI

/// The chat list's rows with each MUC2 room one row (`Muc2Rules.group`,
/// anotherim-js `roomRows`): its picture and name, the newest message of
/// any channel after that channel's name, the unread summed; a tap opens
/// the room's page. Outside a search only: a search lists its hits as they come.
struct Muc2GroupedRows<Row: View>: View {
    @ObservedObject var store: Muc2Store
    let avatars: AvatarService
    let owner: BareJID
    let items: [ChatListItem]
    let grouping: Bool
    let today: Date
    let onOpenRoom: (BareJID, String) -> Void
    @ViewBuilder let row: (ChatListItem) -> Row
    /// The grouped lines of the last draw and the rows they came from: the list redraws for many
    /// reasons (a swipe, the search, another account's rows), the grouping is done again only when
    /// these rows or the store changed. Kept where writing it redraws nothing.
    @State private var cache = LinesCache()

    final class LinesCache {
        var items: [ChatListItem]?
        var lines: [Muc2ListItem] = []
    }

    private var lines: [Muc2ListItem] {
        guard grouping else { return items.map { .row($0) } }
        if cache.items == items { return cache.lines }
        let lines = Muc2Rules.group(items, owner: owner, source: store.groupingSource(owner))
        (cache.items, cache.lines) = (items, lines)
        return lines
    }

    var body: some View {
        ForEach(lines) { line in
            switch line {
            case .row(let item):
                row(item)

            case .head(let head):
                Muc2HeadRow(avatars: avatars, head: head, today: today) { onOpenRoom(owner, head.room) }
            }
        }
        // a change in the store (a channel, a room's name) groups again
        .onReceive(store.objectWillChange) { [cache] _ in cache.items = nil }
    }
}

/// A room's row, drawn as a chat's: the picture, the name and the time,
/// "#channel · " before the newest message, the unread count (muted
/// channels apart, drawn dim when nothing else is).
struct Muc2HeadRow: View {
    let avatars: AvatarService
    let head: Muc2Head
    let today: Date
    let onOpen: () -> Void

    private var entry: ChatEntry { head.newest.entry }
    private var quiet: Bool { head.unread == 0 }

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            ChatListAvatar(avatars: avatars, peer: room, account: head.owner, name: head.name, seed: head.room, isRoom: true)
            ChatListColumn {
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x6) {
                    ChatListName(avatars: avatars, name: head.name, peer: room, account: head.owner, isRoom: true)
                    if !SharedStyle.ChatList.isLargeText {
                        Spacer(minLength: SharedStyle.Space.x8)
                        date
                    }
                }
                HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                    Text(preview)
                        .font(SharedStyle.Fonts.rowPreview)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(SharedStyle.ChatList.previewLines, reservesSpace: !SharedStyle.ChatList.isLargeText)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    if !SharedStyle.ChatList.isLargeText {
                        marks
                            .padding(.top, SharedStyle.Space.x2)
                    }
                }
            } foot: {
                date
                marks
            }
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.ChatList.rowPadding)
        .background(SharedStyle.Colors.Background.light)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(SharedStyle.Colors.Shape.separator)
                .frame(height: 1)
                .padding(.leading, SharedStyle.Space.x16 + SharedListRowIconSize.chatList.size + SharedStyle.Space.x12)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onOpen)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private var date: some View {
        if let date = entry.lastActivityDate {
            Text(date.chatListDateString(referenceDate: today))
                .font(SharedStyle.Fonts.rowDate)
                .foregroundStyle(head.unread > 0 ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                .fixedSize()
        }
    }

    private var room: BareJID? {
        try? BareJID(head.room)
    }

    private var preview: String {
        let words = entry.lastMessage == nil
            ? String(localized: .chatsListLastMsgNoMessages)
            : ChatMessagePreview.text(for: entry, limit: 140)
        return head.from.isEmpty ? words : "#\(head.from) · \(words)"
    }

    private var marks: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if head.mentions > 0 {
                Text("@")
                    .font(SharedStyle.Fonts.badge)
                    .foregroundStyle(Color.white)
                    .frame(width: 20, height: 20)
                    .background(SharedStyle.Colors.Elements.activeFill, in: Circle())
                    .accessibilityLabel(String(localized: "ChatsList.mentioned", defaultValue: "Mentioned"))
            }
            if head.unread + head.mutedUnread > 0 {
                SharedUnreadBadge(count: UInt64(quiet ? head.mutedUnread : head.unread))
                    .opacity(quiet ? 0.45 : 1)
            }
        }
    }
}
