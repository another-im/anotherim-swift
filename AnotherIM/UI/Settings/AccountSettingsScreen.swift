import PhotosUI
import SwiftfulRouting
import SwiftUI
import UIKit

/// One account's page (settings categories note, 2026-12-02): the profile (picture, name edited in place, the
/// address copied by a tap), the status and who sees the profile; Account (on, the WebSocket URL, the passwords,
/// Back up); Devices (Link a device, Verify my devices, Sessions); Contacts and networks (Networks, its Privacy,
/// Blocked); Actions, red.
///
struct AccountSettingsScreen: View {
    @Environment(\.router) private var router
    @Environment(\.settingsPane) private var settingsPane
    @Environment(\.isSettingsPaneRoot) private var isSettingsPaneRoot
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: AccountSettingsViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showsServerPasswordSheet = false
    @State private var showsStoredPasswordSheet = false
    @State private var showsEndpointSheet = false
    @State private var showsClearHistoryAlert = false
    @State private var showsLocalRemovalAlert = false
    @State private var foldersToRemove: AccountRemovalSheet.Folders?
    @State private var showsServerDeletionAlert = false
    @State private var showsBackupSheet = false

    /// made once, with the page: a parent drawn again passes the expression, not a new model
    init(viewModel: @escaping @autoclosure () -> AccountSettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel())
    }

    var body: some View {
        KitForm {
            if let account = viewModel.account {
                profileSection(account)
                statusSection
                accountSection(account)
                devicesSection(account)
                contactsSection(account)
                actionsSection(account)
            } else {
                KitEmptyState(title: String(localized: .settingsAccountsErrorMissing), systemImage: "person.crop.circle.badge.xmark")
                    .listRowBackground(Color.clear)
            }
        }
        .settingsPage(String(localized: .settingsAccountTitle))
        .task(id: env.accountsRevision) {
            await viewModel.activate()
            if let account = viewModel.account {
                await env.historySync.load(account.bareJID)
                await avatars.watch(account.bareJID, account: account.bareJID)
            }
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task { await importAvatar(item) }
        }
        .sharedSheet(isPresented: $showsServerPasswordSheet) {
            AccountPasswordSheet(
                title: String(localized: .settingsAccountPasswordChange),
                footer: String(localized: "Settings.Account.password.serverFooter", defaultValue: "Changed at the server (XEP-0077) and kept here")
            ) { password in
                showsServerPasswordSheet = false
                Task {
                    if await viewModel.changePasswordAtServer(password) {
                        router.showStatusToast(.normal(iconName: "checkmark.circle", title: String(localized: .settingsAccountPasswordChanged)))
                    }
                }
            }
        }
        .sharedSheet(isPresented: $showsStoredPasswordSheet) {
            AccountPasswordSheet(
                title: String(localized: "Settings.Account.password.stored", defaultValue: "Stored password"),
                footer: String(
                    localized: "Settings.Account.password.storedFooter",
                    defaultValue: "Changes only the copy on this device. Use after changing the password elsewhere"
                )
            ) { password in
                showsStoredPasswordSheet = false
                Task {
                    if await viewModel.updateStoredPassword(password) {
                        router.showStatusToast(.normal(iconName: "checkmark.circle", title: String(localized: .settingsAccountPasswordChanged)))
                    }
                }
            }
        }
        .sharedSheet(isPresented: $showsBackupSheet) {
            BackupExportSheet(appEnv: env)
        }
        .sharedSheet(isPresented: $showsEndpointSheet) {
            AccountEndpointSheet(current: viewModel.savedWebsocketURL, error: SignInModel.websocketURLError(for:)) { value in
                showsEndpointSheet = false
                viewModel.websocketURL = value
                Task { await viewModel.saveWebsocketURL() }
            }
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })
        ) {
            Button(String(localized: .globalOk), role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert(String(localized: .settingsAccountHistoryTitle), isPresented: $showsClearHistoryAlert) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: .settingsAccountHistoryClear), role: .destructive) {
                Task {
                    if await viewModel.clearMessageHistory() {
                        router.showStatusToast(.normal(iconName: "trash", title: String(localized: .settingsAccountHistoryCleared)))
                    }
                }
            }
        } message: {
            Text(.settingsAccountHistoryMessage)
        }
        .alert(String(localized: .settingsAccountRemoveLocalTitle), isPresented: $showsLocalRemovalAlert) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: .settingsAccountRemoveLocalAction), role: .destructive) {
                removeLocally()
            }
        } message: {
            Text(AccountRemovalSheet.message)
        }
        .sharedSheet(item: $foldersToRemove) { folders in
            AccountRemovalSheet(folders: folders) { takingFolders in
                foldersToRemove = nil
                removeLocally(takingFolders: takingFolders)
            }
        }
        .alert(String(localized: .settingsAccountDeleteServerTitle), isPresented: $showsServerDeletionAlert) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: .settingsAccountDeleteServerAction), role: .destructive) {
                Task {
                    guard await viewModel.deleteAccountFromServer() else { return }
                    dismissAfterRemoval()
                }
            }
        } message: {
            Text(.settingsAccountDeleteServerMessage)
        }
    }
}

private extension AccountSettingsScreen {
    func profileSection(_ account: AccountRecord) -> some View {
        Section {
            KitProfileHead(
                name: displayName(account),
                address: account.bareJID.rawValue,
                editValue: viewModel.nickname,
                isWorking: viewModel.isWorking,
                onSave: viewModel.canEditProfile ? { name in
                    viewModel.nickname = name
                    Task { await viewModel.saveNickname() }
                } : nil,
                onCopyAddress: {
                    UIPasteboard.general.string = account.bareJID.rawValue
                    router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: .settingsProfileCopyJidConfirmation)))
                },
                picture: {
                    KitEditableAvatar(
                        iconType: avatars.iconType(for: account.bareJID, account: account.bareJID),
                        hasAvatar: avatars.hasAvatar(for: account.bareJID, account: account.bareJID),
                        isEnabled: viewModel.canEditProfile,
                        isUpdating: avatars.isUpdating(account.bareJID),
                        selection: $selectedPhoto,
                        iconSize: .profile,
                        letterSource: viewModel.savedNickname,
                        clearAction: { Task { await viewModel.clearAvatar() } }
                    )
                },
                below: {
                    if viewModel.isOffline {
                        Text(String(localized: .settingsProfileOffline))
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            )
        }
    }

    /// our show and status (`OwnStatusSheet`), and who sees the profile, read before it can be changed
    var statusSection: some View {
        KitSection(note: String(localized: "Settings.Account.visibility.footer", defaultValue: "Contacts always see everything")) {
            OwnStatusRow(model: viewModel.ownStatus, isEnabled: viewModel.account?.enabled == true)
            KitPickerRow(
                title: String(localized: "Settings.Account.visibility", defaultValue: "Who can see my profile"),
                value: (viewModel.visibility ?? .contacts).title,
                selection: Binding(
                    get: { viewModel.visibility ?? .contacts },
                    set: { level in Task { await viewModel.setVisibility(level) } }
                ),
                leading: { SettingsIcon.visibility.tile },
                options: {
                    ForEach(ProfileVisibility.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
            )
            .disabled(viewModel.visibility == nil || !viewModel.canEditProfile || viewModel.isWorking)
        }
    }

    func accountSection(_ account: AccountRecord) -> some View {
        KitSection(title: String(localized: .settingsAccountActionsHeader)) {
            SettingsToggleRow(icon: .power, title: String(localized: "Settings.Account.enabled", defaultValue: "Enabled"), isOn: Binding(
                get: { viewModel.account?.enabled ?? account.enabled },
                set: { on in Task { await viewModel.setEnabled(on) } }
            ))
            .disabled(viewModel.isWorking)
            if account.enabled {
                PushTroubleAccountRows(troubles: env.pushTroubles, account: account.bareJID)
            }
            SettingsLinkRow(
                icon: .network,
                title: String(localized: "Settings.Account.websocketUrl", defaultValue: "WebSocket URL"),
                value: viewModel.savedWebsocketURL.isEmpty
                    ? String(localized: "Settings.Account.websocketUrl.tcp", defaultValue: "TCP")
                    : viewModel.savedWebsocketURL
            ) {
                showsEndpointSheet = true
            }
            .disabled(viewModel.isWorking)
            SettingsLinkRow(icon: .password, title: String(localized: .settingsAccountPasswordChange)) {
                showsServerPasswordSheet = true
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
            SettingsLinkRow(icon: .storedPassword, title: String(localized: "Settings.Account.password.stored", defaultValue: "Stored password")) {
                showsStoredPasswordSheet = true
            }
            .disabled(viewModel.isWorking)
            // the whole install, every account in it (web's views/backup-sheet.ts)
            SettingsLinkRow(icon: .backup, title: String(localized: "Settings.Account.backup", defaultValue: "Back up…")) {
                showsBackupSheet = true
            }
            .disabled(viewModel.isWorking)
        }
    }

    func devicesSection(_ account: AccountRecord) -> some View {
        KitSection(title: String(localized: "Settings.Account.devices", defaultValue: "Devices")) {
            SettingsLinkRow(icon: .linkDevice, title: String(localized: "Settings.Account.linkDevice", defaultValue: "Link a device")) {
                router.showScreen(.sheet) { _ in
                    DeviceLinkSheet(env: env, account: account.bareJID)
                }
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
            SettingsLinkRow(icon: .devices, title: String(localized: "Settings.Account.verifyDevices", defaultValue: "Verify my devices")) {
                router.showScreen(.push) { _ in
                    AccountSecurityScreen(account: account.bareJID, isEnabled: account.enabled)
                }
            }
            SettingsLinkRow(icon: .sessions, title: String(localized: "Sessions.title", defaultValue: "Sessions")) {
                router.showScreen(.push) { _ in
                    SessionsScreen(appEnv: env, account: account.bareJID)
                }
            }
            HistorySyncRow(sync: env.historySync, account: account.bareJID)
            if let isOn = viewModel.syncsFolders {
                SettingsToggleRow(
                    icon: .folders,
                    title: String(localized: "Folder.sync.switch", defaultValue: "Sync folders"),
                    subtitle: isOn
                        ? String(localized: "Folder.sync.on", defaultValue: "One list with this account")
                        : String(localized: "Folder.sync.off", defaultValue: "Nothing is sent or read"),
                    isOn: Binding(get: { isOn }, set: { value in Task { await viewModel.setSyncsFolders(value) } })
                )
                .disabled(viewModel.isWorking)
            }
        }
    }

    func contactsSection(_ account: AccountRecord) -> some View {
        KitSection(title: String(localized: "Settings.Account.contactsAndNetworks", defaultValue: "Contacts and networks")) {
            SettingsLinkRow(icon: .network, title: String(localized: "Networks.title", defaultValue: "Networks")) {
                router.showScreen(.push) { _ in
                    NetworksScreen(account: account.bareJID)
                }
            }
            SettingsLinkRow(icon: .privacy, title: SettingsPage.privacy.title) {
                router.showScreen(.push) { _ in
                    AccountPrivacyScreen(account: account.bareJID)
                }
            }
            SettingsLinkRow(icon: .blocked, title: String(localized: .settingsAccountBlockingHeader)) {
                router.showScreen(.push) { _ in
                    BlockedContactsScreen(appEnv: env, account: account.bareJID)
                }
            }
        }
    }

    func actionsSection(_ account: AccountRecord) -> some View {
        KitSection(title: String(localized: "Actions")) {
            SettingsActionRow(icon: .clearHistory, title: String(localized: .settingsAccountHistoryClear), isDestructive: true) {
                showsClearHistoryAlert = true
            }
            .disabled(viewModel.isWorking)
            SettingsActionRow(icon: .removeAccount, title: String(localized: .settingsAccountRemoveLocalAction), isDestructive: true) {
                Task {
                    let count = await viewModel.foldersToRemove()
                    if count > 0 { foldersToRemove = .init(count: count) } else { showsLocalRemovalAlert = true }
                }
            }
            .disabled(viewModel.isWorking || avatars.isUpdating(account.bareJID))
            SettingsActionRow(icon: .deleteAccount, title: String(localized: .settingsAccountDeleteServerAction), isDestructive: true) {
                showsServerDeletionAlert = true
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        }
    }

    func displayName(_ account: AccountRecord) -> String {
        let nickname = viewModel.savedNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return nickname.isEmpty ? account.bareJID.localpart ?? account.bareJID.rawValue : nickname
    }

    func importAvatar(_ item: PhotosPickerItem) async {
        defer { selectedPhoto = nil }
        viewModel.errorMessage = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self), let image = AvatarService.sourceImage(data) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            await viewModel.publishAvatar(image)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    func removeLocally(takingFolders: Bool = false) {
        Task {
            guard await viewModel.removeAccountLocally(takingFolders: takingFolders) else { return }
            dismissAfterRemoval()
        }
    }

    /// off the page once its account is gone: popped, or at the pane's root the pane emptied
    func dismissAfterRemoval() {
        guard env.rootState == .main else { return }
        if isSettingsPaneRoot, let settingsPane {
            settingsPane.close()
        } else {
            router.dismissScreen()
        }
    }
}

/// One account's keys (Verify my devices): this device's OMEMO keys and the account's other devices, and the server
/// certificates accepted for the account.
struct AccountSecurityScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    let account: BareJID
    let isEnabled: Bool

    var body: some View {
        KitForm {
            if isEnabled {
                OMEMOOwnDevicesView(env: env, owner: account)
            } else {
                Section {
                    SettingsQuietRow(text: String(localized: .securityDevicesAccountDisabled))
                }
            }
            AccountCertificatesSection(env: env, account: account)
        }
        .settingsPage(String(localized: "Settings.Account.verifyDevices", defaultValue: "Verify my devices"))
    }
}
