import PhotosUI
import SwiftfulRouting
import SwiftUI
import UIKit

/// One account's page (porting guide A1 and A8): the profile (nick and
/// avatar), the connection settings, the link-a-device code, the way to the
/// account's security page (its OMEMO keys and devices, its accepted
/// certificates), and the actions --
/// enable, remove, delete at the server, clear the local history.
struct AccountSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: AccountSettingsViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isEditingStatus = false
    @State private var statusDraft = ""
    @State private var showsServerPasswordSheet = false
    @State private var showsStoredPasswordSheet = false
    @State private var showsEndpointSheet = false
    @State private var showsClearHistoryAlert = false
    @State private var showsLocalRemovalAlert = false
    @State private var showsServerDeletionAlert = false
    @State private var showsBackupSheet = false

    init(viewModel: AccountSettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            if let account = viewModel.account {
                profileSection(account)
                presenceSection
                visibilitySection
                accountSection(account)
                serverSection(account)
                dangerSection(account)
            } else {
                ContentUnavailableView(
                    String(localized: .settingsAccountsErrorMissing),
                    systemImage: "person.crop.circle.badge.xmark"
                )
            }
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .settingsAccountTitle),
            subtitle: nil,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task(id: env.accountsRevision) {
            await viewModel.activate()
            if let account = viewModel.account {
                await avatars.request(account.bareJID, account: account.bareJID)
            }
        }
        .onChange(of: selectedPhoto) { _, item in
            guard let item else { return }
            Task {
                await importAvatar(item)
            }
        }
        .sheet(isPresented: $showsServerPasswordSheet) {
            AccountPasswordSheet(
                title: String(localized: .settingsAccountPasswordChange),
                footer: String(
                    localized: "Settings.Account.password.serverFooter",
                    defaultValue: "Changed at the server (XEP-0077) and kept here."
                )
            ) { password in
                showsServerPasswordSheet = false
                Task {
                    if await viewModel.changePasswordAtServer(password) {
                        router.showStatusToast(.normal(
                            iconName: "checkmark.circle",
                            title: String(localized: .settingsAccountPasswordChanged)
                        ))
                    }
                }
            }
        }
        .sheet(isPresented: $showsStoredPasswordSheet) {
            AccountPasswordSheet(
                title: String(localized: "Settings.Account.password.stored", defaultValue: "Stored password"),
                footer: String(
                    localized: "Settings.Account.password.storedFooter",
                    defaultValue: "Only the copy kept on this device changes; use it after the password was changed elsewhere."
                )
            ) { password in
                showsStoredPasswordSheet = false
                Task {
                    if await viewModel.updateStoredPassword(password) {
                        router.showStatusToast(.normal(
                            iconName: "checkmark.circle",
                            title: String(localized: .settingsAccountPasswordChanged)
                        ))
                    }
                }
            }
        }
        .sheet(isPresented: $showsBackupSheet) {
            BackupExportSheet(appEnv: env)
        }
        .sheet(isPresented: $showsEndpointSheet) {
            AccountEndpointSheet(
                current: viewModel.savedWebsocketURL,
                error: SignInModel.websocketURLError(for:)
            ) { value in
                showsEndpointSheet = false
                viewModel.websocketURL = value
                Task {
                    await viewModel.saveWebsocketURL()
                }
            }
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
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
                        router.showStatusToast(.normal(
                            iconName: "trash",
                            title: String(localized: .settingsAccountHistoryCleared)
                        ))
                    }
                }
            }
        } message: {
            Text(.settingsAccountHistoryMessage)
        }
        .alert(String(localized: .settingsAccountRemoveLocalTitle), isPresented: $showsLocalRemovalAlert) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: .settingsAccountRemoveLocalAction), role: .destructive) {
                Task {
                    guard await viewModel.removeAccountLocally() else { return }
                    dismissAfterRemoval()
                }
            }
        } message: {
            Text(String(
                localized: "Settings.Account.removeLocal.cacheMessage",
                defaultValue: "This deletes its local cache: the message history, the files and the encryption keys on this device. The account stays on the server."
            ))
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
    var presenceSection: some View {
        Section(String(localized: "Current status")) {
            if isEditingStatus {
                statusEditor
            } else {
                statusValue
            }

            Text(.settingsAccountPresenceFooter)
                .foregroundColor(SharedStyle.Colors.Text.sub)
                .font(SharedStyle.Fonts.sub1)
        }
    }

    /// Who sees the profile: a menu picker, disabled until the level is read
    /// and while the account is offline.
    var visibilitySection: some View {
        Section {
            Picker(
                String(localized: "Settings.Account.visibility", defaultValue: "Who Can See My Profile"),
                selection: Binding(
                    get: { viewModel.visibility ?? .contacts },
                    set: { level in Task { await viewModel.setVisibility(level) } }
                )
            ) {
                ForEach(ProfileVisibility.allCases) { level in
                    Text(level.title).tag(level)
                }
            }
            .pickerStyle(.menu)
            .disabled(viewModel.visibility == nil || !viewModel.canEditProfile || viewModel.isWorking)
        } footer: {
            Text(String(localized: "Settings.Account.visibility.footer", defaultValue: "Your name, photo and contact card. Contacts always see everything."))
        }
    }

    @ViewBuilder
    var statusValue: some View {
        if viewModel.savedStatusMessage.isEmpty {
            Button(action: beginStatusEditing) {
                HStack(spacing: SharedStyle.Spacing.small) {
                    Text(String(localized: "Status"))
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(SharedStyle.Colors.Text.placeholder)

                    Spacer()

                    Image(systemName: "pencil")
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
                .frame(minHeight: SharedListRowIconSize.extraSmall.size)
            }
            .buttonStyle(.plain)
        } else {
            Button(action: beginStatusEditing) {
                (
                    Text(viewModel.savedStatusMessage)
                        + Text(" ")
                        + Text(Image(systemName: "pencil"))
                )
                .font(SharedStyle.Fonts.body2)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.plain)
        }
    }

    var statusEditor: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.default) {
            TextField(
                String(localized: "Status"),
                text: $statusDraft,
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(SharedStyle.Fonts.body2)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .tint(SharedStyle.Colors.Elements.active)
            .fixedSize(horizontal: false, vertical: true)
            .disabled(viewModel.isWorking)

            HStack {
                Spacer()

                Button(.globalCancel) {
                    statusDraft = viewModel.savedStatusMessage
                    isEditingStatus = false
                }
                .disabled(viewModel.isWorking)

                if viewModel.canSaveStatusMessage(statusDraft) {
                    Button(.globalSave) {
                        let statusMessage = statusDraft
                        Task {
                            viewModel.errorMessage = nil
                            if await viewModel.saveStatusMessage(statusMessage) {
                                isEditingStatus = false
                            }
                        }
                    }
                    .disabled(viewModel.isWorking)
                }
            }
            .font(SharedStyle.Fonts.body3)
            .buttonStyle(.plain)
        }
    }

    func beginStatusEditing() {
        statusDraft = viewModel.savedStatusMessage
        isEditingStatus = true
    }

    func profileSection(_ account: AccountRecord) -> some View {
        Section {
            SharedProfileHeader(
                name: accountDisplayName(account),
                editValue: viewModel.nickname,
                jid: account.bareJID.rawValue,
                isEditable: viewModel.canEditProfile,
                isWorking: viewModel.isWorking,
                onSave: { name in
                    viewModel.nickname = name
                    Task {
                        await viewModel.saveNickname()
                    }
                },
                onCopy: {
                    UIPasteboard.general.string = account.bareJID.rawValue
                    router.showStatusToast(.normal(
                        iconName: "document.on.document",
                        title: String(localized: .settingsProfileCopyJidConfirmation)
                    ))
                },
                avatar: {
                    SharedEditableAvatarView(
                        iconType: avatars.iconType(for: account.bareJID, account: account.bareJID),
                        hasAvatar: avatars.hasAvatar(for: account.bareJID, account: account.bareJID),
                        isEnabled: viewModel.canEditProfile,
                        isUpdating: avatars.isUpdating(account.bareJID),
                        selection: $selectedPhoto,
                        iconSize: .profile,
                        letterSource: viewModel.savedNickname,
                        clearAction: {
                            Task {
                                await viewModel.clearAvatar()
                            }
                        }
                    )
                },
                actions: {
                    if !viewModel.canEditProfile {
                        Text(String(localized: .settingsProfileOffline))
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            )
        }
        .listRowBackground(Color.clear)
    }

    func accountSection(_ account: AccountRecord) -> some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: "power")
                },
                title: String(localized: "Settings.Account.enabled", defaultValue: "Enabled"),
                trailingItem: {
                    Toggle("", isOn: enabledBinding(account))
                        .labelsHidden()
                        .tint(SharedStyle.Colors.Elements.active)
                        .disabled(viewModel.isWorking)
                }
            )

            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: "network")
                },
                title: String(localized: "Settings.Account.websocketUrl", defaultValue: "WebSocket URL"),
                trailingItem: {
                    HStack(spacing: SharedStyle.Spacing.small) {
                        Text(viewModel.savedWebsocketURL.isEmpty
                            ? String(localized: "Settings.Account.websocketUrl.tcp", defaultValue: "TCP")
                            : viewModel.savedWebsocketURL)
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        SharedSettingsAccessoryItem(type: .app)
                    }
                },
                action: {
                    showsEndpointSheet = true
                }
            )
            .disabled(viewModel.isWorking)

            SharedListAttributedRow(
                iconName: "key",
                title: String(localized: .settingsAccountPasswordChange),
                actionIconType: .app,
                action: {
                    showsServerPasswordSheet = true
                }
            )
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)

            SharedListAttributedRow(
                iconName: "key.horizontal",
                title: String(localized: "Settings.Account.password.stored", defaultValue: "Stored password"),
                actionIconType: .app,
                action: {
                    showsStoredPasswordSheet = true
                }
            )
            .disabled(viewModel.isWorking)

            SharedListAttributedRow(
                iconName: "qrcode",
                title: String(localized: "Settings.Account.linkDevice", defaultValue: "Link a device"),
                actionIconType: .app,
                action: {
                    router.showScreen(.sheet) { _ in
                        DeviceLinkSheet(env: env, account: account.bareJID)
                    }
                }
            )
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)

            // The whole install, every account in it, as the web's Backup
            // card writes it (views/backup-sheet.ts).
            SharedListAttributedRow(
                iconName: "externaldrive",
                title: String(localized: "Settings.Account.backup", defaultValue: "Back up…"),
                actionIconType: .app,
                action: {
                    showsBackupSheet = true
                }
            )
            .disabled(viewModel.isWorking)
        } header: {
            Text(.settingsAccountActionsHeader)
        } footer: {
            Text(String(
                localized: "Settings.Account.linkDevice.footer",
                defaultValue: "Link a device shows a code another device scans to sign in to this account without the password."
            ))
        }
    }

    func serverSection(_ account: AccountRecord) -> some View {
        Section(String(localized: "Security & Connection")) {
            SharedListAttributedRow(
                iconName: "lock.shield",
                title: String(localized: "Settings.Account.security", defaultValue: "Security"),
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        AccountSecurityScreen(account: account.bareJID, isEnabled: account.enabled)
                    }
                }
            )

            SharedListAttributedRow(
                iconName: "laptopcomputer.and.iphone",
                title: String(localized: "Sessions.title", defaultValue: "Sessions"),
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        SessionsScreen(appEnv: env, account: account.bareJID)
                    }
                }
            )

            SharedListAttributedRow(
                iconName: "person.crop.circle.badge.xmark",
                title: String(localized: .settingsAccountBlockingHeader),
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        BlockedContactsScreen(appEnv: env, account: account.bareJID)
                    }
                }
            )

            // What the server supports is on Settings' Debug page now.
        }
    }

    func dangerSection(_ account: AccountRecord) -> some View {
        Section(String(localized: "Actions")) {
            SharedListAttributedRow(
                iconName: "trash",
                title: String(localized: .settingsAccountHistoryClear),
                role: .destructive,
                actionIconType: .none,
                action: {
                    showsClearHistoryAlert = true
                }
            )
            .disabled(viewModel.isWorking)

            SharedListAttributedRow(
                iconName: "person.badge.minus",
                title: String(localized: .settingsAccountRemoveLocalAction),
                role: .destructive,
                actionIconType: .none,
                action: {
                    showsLocalRemovalAlert = true
                }
            )
            .disabled(viewModel.isWorking || avatars.isUpdating(account.bareJID))

            SharedListAttributedRow(
                iconName: "person.fill.xmark",
                title: String(localized: .settingsAccountDeleteServerAction),
                role: .destructive,
                actionIconType: .none,
                action: {
                    showsServerDeletionAlert = true
                }
            )
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        }
    }

    func enabledBinding(_ account: AccountRecord) -> Binding<Bool> {
        Binding(
            get: { viewModel.account?.enabled ?? account.enabled },
            set: { enabled in
                Task {
                    await viewModel.setEnabled(enabled)
                }
            }
        )
    }

    func accountDisplayName(_ account: AccountRecord) -> String {
        let nickname = viewModel.savedNickname.trimmingCharacters(in: .whitespacesAndNewlines)
        return nickname.isEmpty
            ? account.bareJID.localpart ?? account.bareJID.rawValue
            : nickname
    }

    func importAvatar(_ item: PhotosPickerItem) async {
        defer { selectedPhoto = nil }
        viewModel.errorMessage = nil

        do {
            guard
                let data = try await item.loadTransferable(type: Data.self),
                let image = UIImage(data: data)
            else {
                throw CocoaError(.fileReadCorruptFile)
            }
            await viewModel.publishAvatar(image)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    func dismissAfterRemoval() {
        if env.rootState == .main {
            router.dismissScreen()
        }
    }
}
