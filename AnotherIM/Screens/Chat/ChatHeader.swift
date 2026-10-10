import SwiftUI

/// What a chat's header shows and does, whichever layout draws it:
/// MobileChatHeader on the phone, DesktopChatHeader on a desk. Under it
/// either way, the chat's own lines ("review the keys", a room's state).
struct ChatHeader<Menu: View> {
    let title: String
    let subtitle: String?
    /// The colour of a contact's presence line (PeerSeen); nil for the plain one.
    var subtitleTone: PeerSeen.Tone?
    let avatar: SharedListRowIconType
    let isSelfChat: Bool
    /// The OMEMO switch; `nil` where it is not offered or not known yet.
    let encrypted: Bool?
    let canCall: Bool
    /// A room's call to start or join, `nil` when there is none.
    let groupCall: (() -> Void)?
    let onBack: () -> Void
    let onInfo: () -> Void
    let onToggleEncryption: () -> Void
    let onShowEncryption: () -> Void
    let onCall: (_ video: Bool) -> Void
    /// The chat's menu (details, pin, mute, keys, block or leave).
    @ViewBuilder let menu: () -> Menu
}

extension View {
    /// The chat's header in the layout's own form, with `below` under it.
    func chatHeader<Menu: View, Below: View>(
        _ header: ChatHeader<Menu>,
        layout: AppLayout,
        @ViewBuilder below: @escaping () -> Below
    ) -> some View {
        modifier(ChatHeaderModifier(header: header, layout: layout, below: below))
    }
}

private struct ChatHeaderModifier<Menu: View, Below: View>: ViewModifier {
    let header: ChatHeader<Menu>
    let layout: AppLayout
    let below: () -> Below

    func body(content: Content) -> some View {
        switch layout {
        case .desktop:
            content.modifier(DesktopChatHeader(header: header, below: below))

        case .mobile:
            content.modifier(MobileChatHeader(header: header, below: below))
        }
    }
}
