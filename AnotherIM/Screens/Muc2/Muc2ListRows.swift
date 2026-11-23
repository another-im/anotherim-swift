import SwiftUI

/// The chat list's rows with each MUC2 room's channels grouped under one
/// head (`Muc2Rules.group`, anotherim-js chat-list.ts): the head folds and
/// unfolds the room and opens its page; a channel the list has no row for
/// (never joined, or a voice channel) is a dimmed line under it. Outside a
/// search only: a search lists its hits as they come.
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §10).
struct Muc2GroupedRows<Row: View>: View {
    @ObservedObject var store: Muc2Store
    let owner: BareJID
    let items: [ChatListItem]
    let grouping: Bool
    let onOpenRoom: (BareJID, String) -> Void
    let onOpenGhost: (Muc2Ghost) -> Void
    @ViewBuilder let row: (ChatListItem) -> Row

    private var lines: [Muc2ListItem] {
        guard grouping else { return items.map { .row($0, inRoom: false) } }
        return Muc2Rules.group(items, owner: owner, source: store.groupingSource(owner))
    }

    var body: some View {
        ForEach(lines) { line in
            switch line {
            case .row(let item, let inRoom):
                row(item)
                    .padding(.leading, inRoom ? SharedStyle.Space.x16 : 0)

            case .head(let head):
                Muc2HeadRow(
                    head: head,
                    onToggle: { store.setCollapsed(owner, head.room, !head.collapsed) },
                    onOpen: { onOpenRoom(owner, head.room) }
                )

            case .ghost(let ghost):
                Muc2GhostRow(ghost: ghost) { onOpenGhost(ghost) }
                    .padding(.leading, SharedStyle.Space.x16)
            }
        }
    }
}

/// A room's head: its name, how many channels, the unread summed (muted
/// apart), a chevron that folds it, and the room's page on the info button.
struct Muc2HeadRow: View {
    let head: Muc2Head
    let onToggle: () -> Void
    let onOpen: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Button(action: onToggle) {
                HStack(spacing: SharedStyle.Space.x8) {
                    Image(systemName: head.collapsed ? "chevron.right" : "chevron.down")
                        .font(SharedStyle.Fonts.caption.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(width: 16)
                    Text(head.name)
                        .font(SharedStyle.Fonts.rowTitle)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    Text(String(localized: "Muc2.list.channels", defaultValue: "\(head.channels) channels"))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(1)
                    Spacer(minLength: SharedStyle.Space.x4)
                    if head.collapsed, head.unread + head.mutedUnread > 0 {
                        Text("\(head.unread > 0 ? head.unread : head.mutedUnread)")
                            .font(SharedStyle.Fonts.badge)
                            .foregroundStyle(.white)
                            .padding(.horizontal, SharedStyle.Space.x6)
                            .padding(.vertical, SharedStyle.Space.x2)
                            .background(head.unread > 0 ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Elements.inactive, in: Capsule())
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(head.collapsed
                ? String(localized: "Muc2.list.unfold", defaultValue: "Show the channels of \(head.name)")
                : String(localized: "Muc2.list.fold", defaultValue: "Hide the channels of \(head.name)"))
            Button(action: onOpen) {
                Image(systemName: "info.circle")
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Muc2.list.openRoom", defaultValue: "Room page"))
        }
        .padding(.horizontal, SharedStyle.Space.x16)
        .padding(.vertical, SharedStyle.Space.x8)
    }
}

/// A channel not in the list, dimmed: `#` for text, a speaker for voice.
struct Muc2GhostRow: View {
    let ghost: Muc2Ghost
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: SharedStyle.Space.x8) {
                Image(systemName: ghost.kind == "voice" ? "speaker.wave.2" : (ghost.kind == "feed" ? "newspaper" : "number"))
                    .frame(width: 16)
                Text(ghost.name)
                    .lineLimit(1)
                Spacer()
            }
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
