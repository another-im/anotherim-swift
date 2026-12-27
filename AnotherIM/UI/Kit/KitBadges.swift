import SwiftUI

/// An unread count on the accent; pale while the chat is muted (style guide, notify rules).
struct KitCountBadge: View {
    let count: UInt64
    var isMuted = false
    var fill = SharedStyle.Colors.Elements.activeFill

    var body: some View {
        Text(count > 999 ? "999+" : String(count))
            .font(SharedStyle.Fonts.badge)
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(SharedStyle.Label.badge)
            .frame(minWidth: SharedStyle.Fonts.element(SharedStyle.Size.badge), minHeight: SharedStyle.Fonts.element(SharedStyle.Size.badge))
            .background(isMuted ? SharedStyle.Colors.Elements.inactive : fill, in: Capsule())
            .accessibilityLabel(String(localized: "Kit.badge.unread", defaultValue: "\(count) unread"))
    }
}

/// "@": unread mentions in a group.
struct KitMentionBadge: View {
    var isMuted = false

    var body: some View {
        Text(verbatim: "@")
            .font(SharedStyle.Fonts.badge)
            .foregroundStyle(.white)
            .frame(width: SharedStyle.Fonts.element(SharedStyle.Size.badge), height: SharedStyle.Fonts.element(SharedStyle.Size.badge))
            .background(isMuted ? SharedStyle.Colors.Elements.inactive : SharedStyle.Colors.Elements.activeFill, in: Circle())
            .accessibilityLabel(String(localized: "Kit.badge.mention", defaultValue: "Mentioned"))
    }
}

/// A read message in the chat was changed since: the mention badge's circle with a pencil.
struct KitEditedBadge: View {
    var isMuted = false

    var body: some View {
        Image(systemName: "pencil")
            .font(SharedStyle.Fonts.badge)
            .foregroundStyle(.white)
            .frame(width: SharedStyle.Fonts.element(SharedStyle.Size.badge), height: SharedStyle.Fonts.element(SharedStyle.Size.badge))
            .background(isMuted ? SharedStyle.Colors.Elements.inactive : SharedStyle.Colors.Elements.activeFill, in: Circle())
            .accessibilityLabel(String(localized: "Kit.badge.edited", defaultValue: "A read message was edited"))
    }
}

/// The presence dot over an avatar's corner, ringed with the ground it sits on.
struct KitPresenceDot: View {
    /// an xmpp show: chat, away, xa, dnd; anything else is plain available
    let show: String
    var ring: Color = Color(.systemBackground)

    var body: some View {
        let side = SharedStyle.Fonts.element(SharedStyle.Size.presenceDot)
        SharedPresenceDot(show: show, size: side)
            .padding(SharedStyle.Space.x2)
            .background(ring, in: Circle())
    }
}

/// A group's or a channel's mark over an avatar's corner, where a person has the presence dot, ringed as the dot is.
struct KitGroupBadge: View {
    var isChannel = false
    var ring: Color = Color(.systemBackground)

    var body: some View {
        let side = SharedStyle.Fonts.element(SharedStyle.Size.badge)
        Image(systemName: isChannel ? "megaphone.fill" : "person.2.fill")
            .font(SharedStyle.Fonts.shapeGlyph(side * 0.5, weight: .medium))
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .frame(width: side, height: side)
            .background(Color(.systemGray5), in: Circle())
            .padding(SharedStyle.Space.x2)
            .background(ring, in: Circle())
            .accessibilityElement()
            .accessibilityLabel(isChannel
                ? String(localized: "ChatsList.channel", defaultValue: "Channel")
                : String(localized: "ChatsList.group", defaultValue: "Group"))
    }
}

/// A small word on its own ground: a role, a hat, "Bot", "Edited".
struct KitTag: View {
    let text: String
    var tint: Color = SharedStyle.Colors.Text.sub

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.caption.weight(.semibold))
            .foregroundStyle(tint)
            .lineLimit(1)
            .padding(SharedStyle.Label.badge)
            .background(tint.opacity(0.12), in: Capsule())
    }
}
