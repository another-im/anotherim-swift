import SwiftUI

/// The strangers whose messages were dropped while "Messages from strangers" is off (anotherim-js
/// blocked-strangers.ts), over the chats: a notice each, the first `BlockedStrangers.shown` until
/// "Show more", so a spam wave cannot push the chats off the screen.
struct ChatListStrangers: View {
    let senders: [BlockedSender]
    /// named where the list is of several
    var account: BareJID?
    let name: (BareJID) -> String
    let onAdd: (BareJID) -> Void
    let onDismiss: (BareJID) -> Void

    @State private var isExpanded = false

    var body: some View {
        let folded = !isExpanded && senders.count > BlockedStrangers.shown
        ForEach(folded ? Array(senders.prefix(BlockedStrangers.shown)) : senders) { sender in
            ChatListStrangerNotice(
                name: name(sender.jid),
                account: account,
                onAdd: { onAdd(sender.jid) },
                onDismiss: { withAnimation(SharedStyle.Motion.bar) { onDismiss(sender.jid) } }
            )
        }
        if senders.count > BlockedStrangers.shown {
            Button(isExpanded ? BlockedStrangers.fewerTitle : BlockedStrangers.moreTitle) {
                withAnimation(SharedStyle.Motion.bar) { isExpanded.toggle() }
            }
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Elements.active)
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget, alignment: .leading)
            .padding(.leading, ChatListRow.textInset)
        }
    }
}

/// One stranger's notice, drawn as a chat's row: who wrote and why it was not shown, Add, and the cross that
/// dismisses it until they write again.
struct ChatListStrangerNotice: View {
    let name: String
    var account: BareJID?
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
                    .truncationMode(.middle)
                Text(BlockedStrangers.why(account))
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
        .accessibilityIdentifier("chatsList.stranger")
    }
}

// the notice's words
extension BlockedStrangers {
    static func wrote(_ name: String) -> String {
        String(localized: "ChatsList.strangers.wrote", defaultValue: "\(name) wrote to you")
    }

    static func why(_ account: BareJID?) -> String {
        if let account {
            return String(localized: "ChatsList.strangers.whyAccount", defaultValue: "Messages from strangers to \(account.rawValue) are off")
        }
        return String(localized: "ChatsList.strangers.why", defaultValue: "Messages from people not in your contacts are off")
    }

    static var dismissTitle: String { String(localized: "ChatsList.strangers.dismiss", defaultValue: "Dismiss") }
    static var addTitle: String { String(localized: "ChatsList.strangers.add", defaultValue: "Add") }
    static var addLabel: String { String(localized: "ChatsList.strangers.addContact", defaultValue: "Add contact") }
    static var moreTitle: String { String(localized: "ChatsList.strangers.more", defaultValue: "Show more") }
    static var fewerTitle: String { String(localized: "ChatsList.strangers.fewer", defaultValue: "Show fewer") }
}
