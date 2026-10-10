import SwiftUI

/// The chat's header on a desk, anotherim-js's (chat-view.ts `#header`):
/// the avatar and the name over the presence or the room's subject at the
/// start, one button to the chat's details; then the tools -- the padlock,
/// the calls, the chat's menu (⋯). No back: the chat fills the pane beside
/// the list. The "review the keys" line stays under it (`below`).
struct DesktopChatHeader<Menu: View, Below: View>: ViewModifier {
    let header: ChatHeader<Menu>
    let below: () -> Below

    func body(content: Content) -> some View {
        content.sharedTopBar(
            title: nil,
            subtitle: nil,
            background: .material(.ultraThinMaterial),
            leading: {
                who
            },
            trailing: {
                tools
            },
            expandable: { _ in
                below()
            }
        )
    }

    private var who: some View {
        Button(action: header.onInfo) {
            HStack(spacing: SharedStyle.Platform.web(10)) {
                SharedAvatarView(
                    iconType: header.avatar,
                    iconSize: .medium,
                    letterSource: header.isSelfChat ? nil : header.title
                )
                VStack(alignment: .leading, spacing: 0) {
                    Text(header.title)
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                    if let subtitle = header.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(header.subtitleTone?.color ?? SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Signal's order and spacing: the padlock, video, call, then the menu.
    private var tools: some View {
        HStack(spacing: SharedStyle.Platform.web(8)) {
            if let encrypted = header.encrypted {
                lock(encrypted: encrypted)
            }
            if let groupCall = header.groupCall {
                DesktopTopBarButton(image: Image(systemName: "phone"), isEnabled: true, action: groupCall)
                    .accessibilityLabel(String(localized: "Rooms.call.start", defaultValue: "Group call"))
            }
            if header.canCall {
                DesktopTopBarButton(image: Image(systemName: "video"), isEnabled: true) { header.onCall(true) }
                    .accessibilityLabel(String(localized: .contactInfoActionVideoCall))
                DesktopTopBarButton(image: Image(systemName: "phone"), isEnabled: true) { header.onCall(false) }
                    .accessibilityLabel(String(localized: .contactInfoActionAudioCall))
            }
            SwiftUI.Menu {
                header.menu()
            } label: {
                DesktopHeaderTool { Image(systemName: "ellipsis") }
            }
            .menuIndicator(.hidden)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Chat.header.details", defaultValue: "Conversation details"))
        }
    }

    /// A click opens the encryption details, as the web's lock does; a long
    /// click offers the switch the phone keeps in its composer.
    private func lock(encrypted: Bool) -> some View {
        SwiftUI.Menu {
            Button(
                encrypted
                    ? String(localized: "Chat.encryption.turnOff", defaultValue: "Stop encrypting this chat")
                    : String(localized: "Chat.encryption.turnOn", defaultValue: "Encrypt this chat"),
                systemImage: encrypted ? "lock.open" : "lock",
                action: header.onToggleEncryption
            )
            Button(String(localized: .omemoSecurityTitle), systemImage: "key", action: header.onShowEncryption)
        } label: {
            DesktopHeaderTool {
                Image(systemName: encrypted ? "lock" : "lock.open")
                    .foregroundStyle(encrypted ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Status.red)
            }
        } primaryAction: {
            header.onShowEncryption()
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: .omemoSecurityTitle))
    }
}
