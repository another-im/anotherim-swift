import SwiftfulRouting
import SwiftUI

enum SettingsScreenParent {
    case main
    case welcome
}

struct SettingsScreenParentKey: EnvironmentKey {
    static let defaultValue = SettingsScreenParent.main
}

extension EnvironmentValues {
    var settingsParent: SettingsScreenParent {
        get { self[SettingsScreenParentKey.self] }
        set { self[SettingsScreenParentKey.self] = newValue }
    }
}

struct SettingsScreen: View {
    // @EnvironmentObject var store: AppStore
    @Environment(\.router) var router
    @Environment(\.settingsParent) var parent

    @State private var selectedAccount: Account?

    var body: some View {
        // Content
        Form {
            Group {
                // Current account
                Section {
                    SettingsAccountView(
                        account: $selectedAccount
                    )
                }
                .listRowBackground(Color.clear)

                // Manage accounts
                Section {
                    SettingsRow(
                        iconName: "pencil",
                        title: L10n.Settings.Profile.edit,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            EditProfileScreen()
                        }
                    }

                    SettingsRow(
                        iconName: "arrow.left.arrow.right",
                        title: L10n.Settings.Accounts.manage,
                        actionIconType: .app
                    ) {
                        // router.showResizableSheet(
                        //     sheetDetents: [.medium],
                        //     selection: nil,
                        //     showDragIndicator: true
                        // ) { _ in
                        //     ManageAccountsScreen()
                        // }
                    }
                }

                // General
                Section(
                    header: Text(L10n.Settings.General.header)
                ) {
                    SettingsRow(
                        iconName: "shield",
                        title: L10n.Settings.General.security,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            SecuritySettingsScreen()
                        }
                    }

                    SettingsRow(
                        iconName: "lock",
                        title: L10n.Settings.General.privacy,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            PrivacySettingsScreen()
                        }
                    }

                    SettingsRow(
                        iconName: "apple.logo",
                        title: L10n.Settings.General.ios,
                        actionIconType: .outside
                    ) {
                        openUrl(urlString: UIApplication.openSettingsURLString)
                    }
                }

                // Preferences
                Section(
                    header: Text(L10n.Settings.Preferences.header)
                ) {
                    SettingsRow(
                        iconName: "paintpalette",
                        title: L10n.Settings.Preferences.interface,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            InterfaceSettingsScreen()
                        }
                    }

                    SettingsRow(
                        iconName: "bell",
                        title: L10n.Settings.Preferences.notifications,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            NotificationsSettingsScreen()
                        }
                    }

                    SettingsRow(
                        iconName: "paperclip",
                        title: L10n.Settings.Preferences.attachments,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            AttachmentsSettingsScreen()
                        }
                    }
                }

                // Support
                Section(
                    header: Text(L10n.Settings.Support.header)
                ) {
                    SettingsRow(
                        iconName: "lightbulb",
                        title: L10n.Settings.Support.help,
                        actionIconType: .app
                    ) {
                        Task {
                            await appStore.send(.conversationsList(.makeAndOpenConversation(with: Const.supportConversationId)))
                        }
                        router.showScreen(.push) { _ in
                            ConversationScreen()
                        }
                    }

                    SettingsRow(
                        iconName: "questionmark.circle",
                        title: L10n.Settings.Support.faq,
                        actionIconType: .outside
                    ) {}
                }

                // About
                Section(
                    header: Text(L10n.Settings.About.header),
                    footer: SettingsFooterView()
                ) {
                    SettingsRow(
                        iconName: "app.badge",
                        title: L10n.Settings.About.application,
                        actionIconType: .outside
                    ) {}

                    SettingsRow(
                        iconName: "document",
                        title: L10n.Settings.About.privacy,
                        actionIconType: .outside
                    ) {}

                    SettingsRow(
                        iconName: "ellipsis.curlybraces",
                        title: L10n.Settings.About.opensource,
                        actionIconType: .outside
                    ) {
                        openUrl(urlString: Const.openSourceUrlString)
                    }

                    SettingsRow(
                        iconName: "star",
                        title: L10n.Settings.About.rate,
                        actionIconType: .outside
                    ) {
                        openUrl(urlString: Const.appstoreReviewUrlString)
                    }
                }
            }
        }
        .padding(.bottom, UIConstants.tabBarHeight)
        .navigationTitle(L10n.Settings.Main.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Color.Material.Background.dark, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .background(Color.Material.Background.light)
        .task {
            for await state in await appStore.stateStream() {
                selectedAccount = state.accounts.list.filter { $0.isActive }.first
            }
        }
    }

    private func openUrl(urlString: String) {
        Task {
            guard let url = URL(string: urlString) else { return }
            await UIApplication.shared.open(url)
        }
    }
}

private struct SettingsAccountView: View {
    @Binding var account: Account?

    var body: some View {
        HStack {
            Spacer()

            VStack(spacing: UIConstants.defaultSpacing) {
                SharedAvatarView(
                    iconType: .charCircle(account?.bareJidStr ?? ""),
                    iconSize: .large
                )

                Text("Nickname")
                    .font(.head2semibold)
                    .foregroundStyle(Color.Material.Text.main)

                Text(account?.bareJidStr ?? "")
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)
            }

            Spacer()
        }
    }
}

private struct SettingsFooterView: View {
    var body: some View {
        HStack {
            Spacer()

            Text(Const.appVersion)
                .font(.body3)
                .foregroundStyle(Color.Material.Text.sub)
                .padding(UIConstants.defaultPadding)

            Spacer()
        }
    }
}
