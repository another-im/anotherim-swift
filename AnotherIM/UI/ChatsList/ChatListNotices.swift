import SwiftUI

/// A stranger whose messages were dropped while "Messages from strangers" is off (anotherim-js
/// blocked-strangers.ts), a notice over the account's chats: who wrote and why it was not shown, Add and the
/// cross that dismisses it until they write again.
struct ChatListStrangerNotice: View {
    let name: String
    let onAdd: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            KitGlyphAvatar(systemImage: "person.crop.circle.badge.xmark", size: .chatList)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(BlockedStrangers.wrote(name))
                    .font(SharedStyle.Fonts.rowTitle)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(2)
                Text(BlockedStrangers.why)
                    .font(SharedStyle.Fonts.rowPreview)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(BlockedStrangers.addTitle, action: onAdd)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .buttonStyle(.plain)
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .accessibilityLabel(BlockedStrangers.addLabel)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(SharedStyle.Fonts.footnote.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(BlockedStrangers.dismissTitle)
        }
        .padding(.leading, SharedStyle.Space.x16)
        .padding(.trailing, SharedStyle.Space.x4)
        .padding(.vertical, SharedStyle.ChatList.rowPadding)
        .overlay(alignment: .bottom) {
            KitRowSeparator(leadingInset: ChatListRow.textInset)
        }
        .accessibilityElement(children: .contain)
    }
}

/// "Show more" or "Show fewer" under the strangers' notices, when there are more than the list shows.
struct ChatListStrangersMore: View {
    let isExpanded: Bool
    let action: () -> Void

    var body: some View {
        Button(isExpanded ? BlockedStrangers.fewerTitle : BlockedStrangers.moreTitle, action: action)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Elements.active)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget, alignment: .leading)
            .padding(.leading, ChatListRow.textInset)
    }
}

/// A room with channels as one row (style guide 4в31): its picture, the group's mark and its name, the time of the
/// newest message from any channel, "#channel · " and that message, the unread of the channels not muted (pale when
/// only muted ones have any), "@" for a mention. No swipes and no menu; a tap opens the room's page.
struct ChatListRoomRow: View {
    let avatars: AvatarService
    let head: Muc2Head
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: SharedStyle.Space.x12) {
                if let room = try? BareJID(head.room) {
                    KitAvatar(avatars: avatars, jid: room, account: head.owner, size: .chatList, name: head.name, isRoom: true)
                } else {
                    KitGlyphAvatar(systemImage: "person.2", seed: head.room, size: .chatList)
                }
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x6) {
                        Image(systemName: "person.2.fill")
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .frame(width: SharedStyle.Size.markSlot)
                            .accessibilityHidden(true)
                        Text(head.name)
                            .font(SharedStyle.Fonts.rowTitle)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                        Spacer(minLength: SharedStyle.Space.x8)
                        if let date = head.newest.entry.lastActivityDate {
                            Text(date.chatListDateString())
                                .font(SharedStyle.Fonts.rowDate)
                                .foregroundStyle(head.unread > 0 ? SharedStyle.Colors.Elements.active : SharedStyle.Colors.Text.sub)
                                .fixedSize()
                        }
                    }
                    HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                        preview
                            .font(SharedStyle.Fonts.rowPreview)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(SharedStyle.ChatList.previewLines, reservesSpace: true)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        marks
                            .padding(.top, SharedStyle.Space.x2)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.ChatList.rowPadding)
            .overlay(alignment: .bottom) {
                KitRowSeparator(leadingInset: ChatListRow.textInset)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(KitRowButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var preview: Text {
        let words = ChatMessagePreview.text(for: head.newest.entry, limit: 140)
        let message = words.isEmpty ? String(localized: .chatsListLastMsgNoMessages) : words
        return head.from.isEmpty ? Text(verbatim: message) : Text(verbatim: "#\(head.from) · \(message)")
    }

    private var marks: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if head.mentions > 0 {
                KitMentionBadge(isMuted: false)
            }
            if head.unread > 0 {
                KitCountBadge(count: UInt64(head.unread))
            } else if head.mutedUnread > 0 {
                KitCountBadge(count: UInt64(head.mutedUnread), isMuted: true)
            }
        }
    }
}

// the notice's words
extension BlockedStrangers {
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
