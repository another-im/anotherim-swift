import SwiftUI

/// The chat's header on the phone: back, the name over the presence in
/// the middle, then the calls and the avatar that opens the chat's menu.
struct MobileChatHeader<Menu: View, Below: View>: ViewModifier {
    let header: ChatHeader<Menu>
    let below: () -> Below

    func body(content: Content) -> some View {
        content.sharedTopBar(
            title: header.title,
            subtitle: header.subtitle,
            titleAction: header.onInfo,
            background: .material(.ultraThinMaterial),
            leading: {
                SharedTopBarButton(image: Image(systemName: "chevron.left"), action: header.onBack)
            },
            trailing: {
                trailing
            },
            expandable: { _ in
                below()
            }
        )
    }

    private var trailing: some View {
        HStack(spacing: SharedStyle.Spacing.small) {
            if let groupCall = header.groupCall {
                SharedTopBarButton(image: Image(systemName: "phone"), action: groupCall)
                    .accessibilityLabel(String(localized: "Rooms.call.start", defaultValue: "Group call"))
            }
            if header.canCall {
                SharedTopBarButton(image: Image(systemName: "phone")) { header.onCall(false) }
                    .accessibilityLabel(String(localized: .contactInfoActionAudioCall))
                SharedTopBarButton(image: Image(systemName: "video")) { header.onCall(true) }
                    .accessibilityLabel(String(localized: .contactInfoActionVideoCall))
            }

            SwiftUI.Menu {
                header.menu()
            } label: {
                SharedAvatarView(
                    iconType: header.avatar,
                    iconSize: .medium,
                    letterSource: header.isSelfChat ? nil : header.title
                )
            }
        }
    }
}
