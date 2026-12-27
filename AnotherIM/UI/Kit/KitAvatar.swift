import SwiftUI

/// A person's, a group's or an account's picture, the letter on its colour until a picture comes, with the
/// presence dot when asked. The picture is the avatar service's (`PeerAvatarView`); sizes are the guide's.
struct KitAvatar: View {
    let avatars: AvatarService
    let jid: BareJID
    let account: BareJID
    var size: SharedListRowIconSize = .medium
    /// what the letter is taken from: the shown name, else the address
    var name: String?
    var isRoom = false
    var showsNetwork = true
    /// an xmpp show for the dot; nil draws none
    var presence: String?
    var ring: Color = Color(.systemBackground)

    var body: some View {
        PeerAvatarView(avatars: avatars, jid: jid, account: account, iconSize: size, letterSource: name, isRoom: isRoom, showsNetwork: showsNetwork)
            .overlay(alignment: .bottomTrailing) {
                if let presence {
                    KitPresenceDot(show: presence, ring: ring)
                        .offset(x: SharedStyle.Space.x2, y: SharedStyle.Space.x2)
                }
            }
            .accessibilityHidden(true)
    }
}

/// A picture with no service behind it: a letter on the colour of `seed`, or a glyph, for a row that is not
/// a person (a new group, a gateway, a placeholder).
struct KitGlyphAvatar: View {
    let systemImage: String
    var seed = ""
    var size: SharedListRowIconSize = .medium

    var body: some View {
        let side = SharedStyle.Fonts.element(size.size)
        let style = SharedStyle.Avatar.style(for: seed)
        Image(systemName: systemImage)
            .font(SharedStyle.Fonts.shapeGlyph(side * 0.42, weight: .medium))
            .foregroundStyle(seed.isEmpty ? SharedStyle.Colors.Elements.active : style.ink)
            .frame(width: side, height: side)
            .background(seed.isEmpty ? SharedStyle.Colors.Elements.active.opacity(0.12) : style.fill, in: Circle())
            .accessibilityHidden(true)
    }
}
