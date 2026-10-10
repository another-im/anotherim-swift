import SwiftUI

/// What the desktop chat list's header does, handed in by DesktopScreen.
struct DesktopListActions {
    let account: () -> SettingsAccountState?
    let openAccount: (SettingsAccountState) -> Void
    let openNotifications: () -> Void
    let openSettings: () -> Void
    let openContacts: () -> Void
    let openCalls: () -> Void
    let openSavedMessages: (BareJID) -> Void
}

/// The desktop chat list's header row, anotherim-js's (chat-list.ts
/// `#title`, from ChatListHeader.qml): our avatar with the connection's dot
/// and our nickname or JID over the connection in words, as one button
/// that opens the account menu (the account's details and calls, then the
/// app's Notifications and Preferences), then the search glass and the
/// pencil (the user, 2026-10-10: "two icons, search and write").
struct DesktopListHeaderMe: View {
    @ObservedObject var avatars: AvatarService
    let account: SettingsAccountState?
    let actions: DesktopListActions

    var body: some View {
        Menu {
            if let account {
                Button(String(localized: "Desktop.accountDetails", defaultValue: "Account details…"), systemImage: "person.crop.circle") {
                    actions.openAccount(account)
                }
            }
            Button(String(localized: .tabsNameContacts), systemImage: "person.2", action: actions.openContacts)
            Button(String(localized: .tabsNameCalls), systemImage: "phone", action: actions.openCalls)
            Divider()
            Button(String(localized: "Desktop.notifications", defaultValue: "Notifications…"), systemImage: "bell", action: actions.openNotifications)
            Button(String(localized: "Desktop.preferences", defaultValue: "Preferences…"), systemImage: "gearshape", action: actions.openSettings)
        } label: {
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                if let account {
                    SharedAvatarView(
                        iconType: avatars.iconType(for: account.id, account: account.id),
                        iconSize: .small,
                        letterSource: account.nickname
                    )
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(account.connection.tint(enabled: account.record.enabled))
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(SharedStyle.Colors.Background.light, lineWidth: 2))
                    }
                    .task(id: account.id) {
                        await avatars.request(account.id, account: account.id)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        Text(account.nickname ?? account.id.rawValue)
                            .font(SharedStyle.Fonts.body2semibold)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                        Text(account.connection.label(enabled: account.record.enabled))
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(account.connection.tint(enabled: account.record.enabled))
                            .lineLimit(1)
                    }
                } else {
                    Text(String(localized: .chatsListTitle))
                        .font(SharedStyle.Fonts.title1)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(.plain)
        .layoutPriority(1)
        .accessibilityLabel(account?.id.rawValue ?? String(localized: .chatsListTitle))
    }
}

/// A header tool as the web client draws them: the glyph alone, no disc,
/// at the web's 18px (the user: "icons should be smaller (like in chat)").
struct DesktopHeaderTool<Label: View>: View {
    static var size: CGFloat { 32 }

    @ViewBuilder let label: () -> Label

    var body: some View {
        label()
            .font(.system(size: 17, weight: .regular))
            .foregroundStyle(SharedStyle.Colors.Elements.active)
            .frame(width: Self.size, height: Self.size)
            .contentShape(Rectangle())
    }
}
