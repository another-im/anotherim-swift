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
            HStack(spacing: SharedStyle.Platform.web(10)) {
                if let account {
                    SharedAvatarView(
                        iconType: avatars.iconType(for: account.id, account: account.id),
                        iconSize: .small,
                        letterSource: account.nickname
                    )
                    .overlay(alignment: .bottomTrailing) {
                        Circle()
                            .fill(account.connection.tint(enabled: account.record.enabled))
                            .frame(width: SharedStyle.Platform.web(11), height: SharedStyle.Platform.web(11))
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
                            .font(SharedStyle.Fonts.body4)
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

/// The chat list's header on a desk, the web client's row: us (the account
/// menu), then search (Cmd-F) and the pencil, with Signal's search field
/// always under it (the user, 2026-10-10, with Signal Desktop's screenshot);
/// the glass and Cmd-F put the cursor in it.
struct DesktopChatsListHeader<ComposeItems: View>: ViewModifier {
    @EnvironmentObject private var env: AppEnvironment
    let actions: DesktopListActions
    @Binding var searchString: String
    @ViewBuilder let composeItems: () -> ComposeItems
    @FocusState private var searchFocused: Bool

    func body(content: Content) -> some View {
        content.sharedTopBar(
            title: nil,
            subtitle: nil,
            leading: {
                DesktopListHeaderMe(avatars: env.avatars, account: actions.account(), actions: actions)
            },
            trailing: {
                HStack(spacing: 0) {
                    Button {
                        searchFocused = true
                    } label: {
                        DesktopHeaderTool { Image(systemName: "magnifyingglass") }
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut("f", modifiers: .command)
                    .accessibilityLabel(String(localized: "ChatsList.search", defaultValue: "Search"))

                    Menu {
                        composeItems()
                    } label: {
                        DesktopHeaderTool { Image(systemName: "square.and.pencil") }
                    }
                    .menuIndicator(.hidden)
                    // The glyph alone, as the glass beside it: no bezel.
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .accessibilityLabel(String(localized: .chatsListNewChat))
                }
            },
            expandable: { _ in
                DesktopSearchField(text: $searchString, isFocused: $searchFocused)
            }
        )
    }
}

/// Signal's search field on a desk: a filled box with rounded corners and
/// no border, the glass and "Search" in it, the clear button once there is
/// text; Escape empties it and lets go of the cursor. Fixed in height, so
/// it never moves the header it sits under.
struct DesktopSearchField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        HStack(spacing: SharedStyle.Platform.web(6)) {
            Image(systemName: "magnifyingglass")
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(SharedStyle.Colors.Text.sub)

            TextField(String(localized: .globalSearch), text: $text)
                .textFieldStyle(.plain)
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused(isFocused)
                .onKeyPress(.escape) {
                    text = ""
                    isFocused.wrappedValue = false
                    return .handled
                }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: .globalCancel))
            }
        }
        .padding(.horizontal, SharedStyle.Platform.web(10))
        .frame(height: SharedStyle.Platform.web(30))
        .background(
            SharedStyle.Colors.Text.sub.opacity(0.12),
            in: RoundedRectangle(cornerRadius: SharedStyle.Platform.web(8), style: .continuous)
        )
        .padding(.horizontal, SharedStyle.Platform.web(12))
        .padding(.bottom, SharedStyle.Platform.web(8))
    }
}
