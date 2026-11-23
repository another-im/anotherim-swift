import SwiftUI

/// A shared contact (https://ns.another.im/contact/0, libtacky's content `contact`), as
/// anotherim-js `views/rows/contact-card.ts` draws it: the picture when the
/// card names a JID, the name the sender gave it, the JID and the phones
/// (a tap copies one). Message opens the chat with the JID; Add contact
/// opens the Add contact sheet with the JID (or, for phones alone, the
/// first phone, which a gateway may reach) typed in; Copy copies the
/// address. Nothing is added without the reader's tap: the name is only
/// the sender's word.
///
/// The web hides Add contact for someone already in the roster; this card
/// always offers it (the sheet tells), since a roster read arriving after
/// the row was measured would change its height.
struct ChatContactCard: View {
    /// Not observed: the picture follows its own slot (`PeerAvatarView`).
    let avatars: AvatarService
    @Environment(\.chatCardActions) private var actions

    let card: TackyContactCard
    let owner: BareJID

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                picture
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(card.displayName ?? ChatLocationText.contactWord)
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(2)
                    if !card.jid.isEmpty, card.jid != card.displayName {
                        Text(card.jid)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    // A card of phones alone is headed by the first: not said twice.
                    ForEach(Array(card.phones.enumerated()).filter { $0.element != card.displayName }, id: \.offset) { _, phone in
                        Button {
                            actions.copy(phone)
                        } label: {
                            Text(phone)
                                .font(SharedStyle.Fonts.caption)
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint(String(localized: .chatMessageActionsCopy))
                    }
                }
            }
            if !isOwn, !card.addressToAdd.isEmpty {
                ChatCardActionRow {
                    if let jid {
                        ChatCardActionButton(
                            title: String(localized: "Chat.card.contact.message", defaultValue: "Message"),
                            systemImage: "bubble.left"
                        ) {
                            actions.openChat(jid)
                        }
                    }
                    ChatCardActionButton(
                        title: String(localized: "Chat.card.contact.add", defaultValue: "Add contact"),
                        systemImage: "person.badge.plus"
                    ) {
                        actions.addContact(card.addressToAdd, card.name)
                    }
                    ChatCardActionButton(
                        title: String(localized: .chatMessageActionsCopy),
                        systemImage: "document.on.document"
                    ) {
                        actions.copy(card.jid.isEmpty ? card.phones.joined(separator: "\n") : card.jid)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// The JID's picture, or the contact glyph for a card of phones alone.
    /// A fixed size either way: the picture may come after the row is measured.
    @ViewBuilder
    private var picture: some View {
        if let jid {
            PeerAvatarView(avatars: avatars, jid: jid, account: owner, iconSize: .small, letterSource: card.displayName)
        } else {
            Image(systemName: "person.crop.circle.fill")
                .font(.system(size: 32))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(width: SharedListRowIconSize.small.size, height: SharedListRowIconSize.small.size)
                .accessibilityHidden(true)
        }
    }

    private var jid: BareJID? {
        card.jid.isEmpty ? nil : try? BareJID(card.jid)
    }

    /// Our own card: neither Message nor Add contact.
    private var isOwn: Bool {
        jid == owner
    }
}
