import another_xmpp
import SwiftUI
import UIKit

struct SettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: SettingsViewModel

    init(viewModel: SettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        // Content
        Form {
            Group {
                // Current account
                Section {
                    SettingsAccountView(jid: viewModel.owner)
                }
                .listRowBackground(Color.clear)

                // Manage accounts
                Section {
                    SharedListAttributedRow(
                        iconName: "pencil",
                        title: L10n.Settings.Profile.edit,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            Text("Under construction")
                            // EditProfileScreen()
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "arrow.left.arrow.right",
                        title: L10n.Settings.Accounts.manage,
                        actionIconType: .app
                    ) {
                        router.showResizableSheet(
                            sheetDetents: [.medium],
                            selection: nil,
                            showDragIndicator: true
                        ) { _ in
                            Text("Under construction")
                            // ManageAccountsScreen()
                        }
                    }
                }

                // General
                Section(
                    header: Text(L10n.Settings.General.header)
                ) {
                    SharedListAttributedRow(
                        iconName: "shield",
                        title: L10n.Settings.General.security,
                        actionIconType: .appWithWarning // UserData.General.Security.encryptionEnabled ? .app : .appWithWarning
                    ) {
                        router.showScreen(.push) { _ in
                            Text("Under construction")
                            // SecuritySettingsScreen()
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "lock",
                        title: L10n.Settings.General.privacy,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            Text("Under construction")
                            // PrivacySettingsScreen()
                        }
                    }

                    SharedListAttributedRow(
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
                    SharedListAttributedRow(
                        iconName: "paintpalette",
                        title: L10n.Settings.Preferences.interface,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            Text("Under construction")
                            // InterfaceSettingsScreen()
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "bell",
                        title: L10n.Settings.Preferences.notifications,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            Text("Under construction")
                            // NotificationsSettingsScreen()
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "paperclip",
                        title: L10n.Settings.Preferences.attachments,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            Text("Under construction")
                            // AttachmentsSettingsScreen()
                        }
                    }
                }

                // Support
                Section(
                    header: Text(L10n.Settings.Support.header)
                ) {
                    SharedListAttributedRow(
                        iconName: "lightbulb",
                        title: L10n.Settings.Support.help,
                        actionIconType: .app
                    ) {
                        // Task {
                        //     await appStore.send(.conversationsList(.makeAndOpenConversation(with: Const.supportConversationId)))
                        // }
                        router.showScreen(.push) { _ in
                            Text("Under construction")
                            // ConversationScreen()
                        }
                    }

                    SharedListAttributedRow(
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
                    SharedListAttributedRow(
                        iconName: "app.badge",
                        title: L10n.Settings.About.application,
                        actionIconType: .outside
                    ) {}

                    SharedListAttributedRow(
                        iconName: "document",
                        title: L10n.Settings.About.privacy,
                        actionIconType: .outside
                    ) {}

                    SharedListAttributedRow(
                        iconName: "ellipsis.curlybraces",
                        title: L10n.Settings.About.opensource,
                        actionIconType: .outside
                    ) {
                        openUrl(urlString: AppVersion.openSourceUrlString)
                    }

                    SharedListAttributedRow(
                        iconName: "star",
                        title: L10n.Settings.About.rate,
                        actionIconType: .outside
                    ) {
                        openUrl(urlString: AppVersion.appstoreReviewUrlString)
                    }
                }

                // Diagnostics
                Section(
                    header: Text("Diagnostics")
                ) {
                    SharedListAttributedRow(
                        iconName: "doc.text.magnifyingglass",
                        title: "Log Actions",
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            LogActionsScreen()
                                .environmentObject(env)
                        }
                    }
                }

                Spacer()
                    .listRowBackground(Color.clear)
            }
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.Main.title,
            subtitle: nil
        )
        .task {
            await viewModel.start()
        }
    }

    private func openUrl(urlString: String) {
        Task {
            guard let url = URL(string: urlString) else { return }
            await UIApplication.shared.open(url)
        }
    }

    private struct SettingsFooterView: View {
        var body: some View {
            HStack {
                Spacer()

                Text(AppVersion.version)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)
                    .padding(UIConstants.Padding.default)

                Spacer()
            }
        }
    }
}

private struct SettingsAccountView: View {
    @Environment(\.router) var router

    let jid: BareJID

    var body: some View {
        HStack {
            Spacer()

            VStack(spacing: UIConstants.Spacing.default) {
                SharedAvatarView(
                    iconType: .charCircle(jid.rawValue),
                    iconSize: .large
                )

                Text("Nickname")
                    .font(.head2semibold)
                    .foregroundStyle(Color.Material.Text.main)

                Button {
                    UIPasteboard.general.string = jid.rawValue
                    router.showStatusToast(
                        .normal(
                            iconName: "document.on.document",
                            title: L10n.Settings.Profile.CopyJid.confirmation
                        )
                    )
                } label: {
                    HStack(spacing: UIConstants.Spacing.default) {
                        Text(jid.rawValue)
                            .foregroundStyle(Color.Material.Text.sub)

                        Image(systemName: "document.on.document")
                            .foregroundStyle(Color.Material.Elements.active)
                    }
                    .font(.body3)
                }
            }

            Spacer()
        }
    }
}
