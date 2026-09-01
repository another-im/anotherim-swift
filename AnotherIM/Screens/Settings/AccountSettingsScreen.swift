import PhotosUI
import SwiftfulRouting
import SwiftUI

struct AccountSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: AccountSettingsViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showsPasswordSheet = false
    @State private var pendingPasswordChange: String?
    @State private var showsClearHistoryAlert = false
    @State private var showsLocalRemovalAlert = false
    @State private var showsServerDeletionAlert = false

    init(viewModel: AccountSettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            if let account = viewModel.account {
                avatarSection(account)
                nicknameSection
                presenceSection
                securitySection(account)
                blockingSection(account)
                capabilitiesSection(account)
                accountActionsSection(account)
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
        .onDisappear {
            viewModel.cancelRegistrationChallenge()
        }
        .sheet(
            isPresented: $showsPasswordSheet,
            onDismiss: {
                guard let password = pendingPasswordChange else { return }
                pendingPasswordChange = nil
                Task {
                    if await viewModel.changePassword(password) {
                        router.showStatusToast(.normal(
                            iconName: "checkmark.circle",
                            title: String(localized: .settingsAccountPasswordChanged)
                        ))
                    }
                }
            }
        ) {
            AccountPasswordSheet { password in
                pendingPasswordChange = password
                showsPasswordSheet = false
            }
        }
        .sheet(
            isPresented: Binding(
                get: { viewModel.registrationChallenge != nil },
                set: { if !$0 { viewModel.cancelRegistrationChallenge() } }
            )
        ) {
            if let challenge = viewModel.registrationChallenge {
                AccountRegistrationChallengeSheet(
                    challenge: challenge,
                    initialValues: viewModel.registrationInitialValues,
                    submit: viewModel.finishRegistrationChallenge(values:),
                    cancel: viewModel.cancelRegistrationChallenge
                )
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
            Text(.settingsAccountRemoveLocalMessage)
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
    func avatarSection(_ account: AccountRecord) -> some View {
        Section(String(localized: .settingsProfileEdit)) {
            profileAvatar(account.bareJID)
                .padding(.vertical, SharedStyle.Padding.small)

            if !viewModel.canEditProfile {
                Text(String(localized: .settingsProfileOffline))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    var nicknameSection: some View {
        Section(String(localized: .settingsProfileNickname)) {
            SharedNicknameEditor(
                title: String(localized: .settingsProfileNickname),
                text: $viewModel.nickname,
                isEnabled: viewModel.canEditProfile,
                canSave: viewModel.canSaveNickname,
                isWorking: viewModel.isWorking,
                action: {
                    Task {
                        await viewModel.saveNickname()
                    }
                }
            )
        }
    }

    var presenceSection: some View {
        // Section(String(localized:).Settings.Account.Presence.header) {
        Section {
            VStack {
                TextField(
                    String(localized: .settingsAccountPresenceStatus),
                    text: $viewModel.statusMessage,
                    axis: .vertical
                )
                .lineLimit(1 ... 4)

                Button(String(localized: .settingsAccountPresenceSave)) {
                    Task {
                        await viewModel.saveStatusMessage()
                    }
                }
                .disabled(!viewModel.canSaveStatusMessage || viewModel.isWorking)
            }
        } footer: {
            Text(.settingsAccountPresenceFooter)
        }
    }

    func securitySection(_ account: AccountRecord) -> some View {
        Section(String(localized: .settingsAccountSecurityHeader)) {
            SharedListAttributedRow(
                iconName: "lock.shield",
                title: String(localized: .settingsGeneralSecurity),
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        SecuritySettingsScreen(appEnv: env, account: account)
                    }
                }
            )
        }
    }

    func blockingSection(_ account: AccountRecord) -> some View {
        Section(String(localized: .settingsAccountBlockingHeader)) {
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
        }
    }

    func capabilitiesSection(_ account: AccountRecord) -> some View {
        Section(String(localized: .settingsAccountCapabilitiesHeader)) {
            SharedListAttributedRow(
                iconName: "server.rack",
                title: String(localized: .settingsAccountCapabilitiesHeader),
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        ServerCapabilitiesScreen(appEnv: env, account: account.bareJID)
                    }
                }
            )
        }
    }

    func accountActionsSection(_ account: AccountRecord) -> some View {
        Section {
            Button(String(localized: .settingsAccountPasswordChange)) {
                showsPasswordSheet = true
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)

            Button(String(localized: .settingsAccountHistoryClear), role: .destructive) {
                showsClearHistoryAlert = true
            }
            .disabled(!account.enabled || viewModel.isWorking)

            Button(String(localized: .settingsAccountRemoveLocalAction), role: .destructive) {
                showsLocalRemovalAlert = true
            }
            .disabled(viewModel.isWorking || avatars.isUpdating(account.bareJID))

            Button(String(localized: .settingsAccountDeleteServerAction), role: .destructive) {
                showsServerDeletionAlert = true
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        } header: {
            Text(String(localized: .settingsAccountActionsHeader))
        } footer: {
            Text(account.bareJID.rawValue)
        }
    }

    func profileAvatar(_ account: BareJID) -> some View {
        VStack(spacing: SharedStyle.Spacing.default) {
            SharedEditableAvatarView(
                iconType: avatars.iconType(for: account, account: account),
                hasAvatar: avatars.hasAvatar(for: account, account: account),
                isEnabled: viewModel.canEditProfile,
                isUpdating: avatars.isUpdating(account),
                selection: $selectedPhoto,
                clearAction: {
                    Task {
                        await clearAvatar(account)
                    }
                }
            )

            Button {
                UIPasteboard.general.string = account.rawValue
                router.showStatusToast(.normal(
                    iconName: "document.on.document",
                    title: String(localized: .settingsProfileCopyJidConfirmation)
                ))
            } label: {
                HStack(spacing: SharedStyle.Spacing.small) {
                    Text(account.rawValue)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                    Image(systemName: "document.on.document")
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
                .font(SharedStyle.Fonts.body3)
            }
        }
        .frame(maxWidth: .infinity)
    }

    func importAvatar(_ item: PhotosPickerItem) async {
        defer { selectedPhoto = nil }
        viewModel.errorMessage = nil

        do {
            guard
                let account = viewModel.account?.bareJID,
                let data = try await item.loadTransferable(type: Data.self)
            else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try await avatars.publish(data, account: account)
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }

    func clearAvatar(_ account: BareJID) async {
        viewModel.errorMessage = nil

        do {
            try await avatars.clear(account: account)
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
