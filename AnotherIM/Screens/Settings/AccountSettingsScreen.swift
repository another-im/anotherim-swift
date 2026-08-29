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
                blockingSection
                capabilitiesSection
                accountActionsSection(account)
            } else {
                ContentUnavailableView(
                    L10n.Settings.Accounts.Error.missing,
                    systemImage: "person.crop.circle.badge.xmark"
                )
            }
        }
        .background(Color.Material.Background.light)
        .sharedTopBar(
            title: L10n.Settings.Account.title,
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
                            title: L10n.Settings.Account.Password.changed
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
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
        .alert(L10n.Settings.Account.History.title, isPresented: $showsClearHistoryAlert) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Settings.Account.History.clear, role: .destructive) {
                Task {
                    if await viewModel.clearMessageHistory() {
                        router.showStatusToast(.normal(
                            iconName: "trash",
                            title: L10n.Settings.Account.History.cleared
                        ))
                    }
                }
            }
        } message: {
            Text(L10n.Settings.Account.History.message)
        }
        .alert(L10n.Settings.Account.RemoveLocal.title, isPresented: $showsLocalRemovalAlert) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Settings.Account.RemoveLocal.action, role: .destructive) {
                Task {
                    guard await viewModel.removeAccountLocally() else { return }
                    dismissAfterRemoval()
                }
            }
        } message: {
            Text(L10n.Settings.Account.RemoveLocal.message)
        }
        .alert(L10n.Settings.Account.DeleteServer.title, isPresented: $showsServerDeletionAlert) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Settings.Account.DeleteServer.action, role: .destructive) {
                Task {
                    guard await viewModel.deleteAccountFromServer() else { return }
                    dismissAfterRemoval()
                }
            }
        } message: {
            Text(L10n.Settings.Account.DeleteServer.message)
        }
    }
}

private extension AccountSettingsScreen {
    func avatarSection(_ account: AccountRecord) -> some View {
        Section(L10n.Settings.Profile.edit) {
            profileAvatar(account.bareJID)
                .padding(.vertical, UIConstants.Padding.small)

            if !viewModel.canEditProfile {
                Text(L10n.Settings.Profile.offline)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)
            }
        }
    }

    var nicknameSection: some View {
        Section(L10n.Settings.Profile.nickname) {
            SharedNicknameEditor(
                title: L10n.Settings.Profile.nickname,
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
        // Section(L10n.Settings.Account.Presence.header) {
        Section {
            VStack {
                TextField(
                    L10n.Settings.Account.Presence.status,
                    text: $viewModel.statusMessage,
                    axis: .vertical
                )
                .lineLimit(1 ... 4)

                Button(L10n.Settings.Account.Presence.save) {
                    Task {
                        await viewModel.saveStatusMessage()
                    }
                }
                .disabled(!viewModel.canSaveStatusMessage || viewModel.isWorking)
            }
        } footer: {
            Text(L10n.Settings.Account.Presence.footer)
        }
    }

    func securitySection(_ account: AccountRecord) -> some View {
        Section(L10n.Settings.Account.Security.header) {
            SharedListAttributedRow(
                iconName: "lock.shield",
                title: L10n.Settings.General.security,
                actionIconType: .app,
                action: {
                    router.showScreen(.push) { _ in
                        SecuritySettingsScreen(appEnv: env, account: account)
                    }
                }
            )
        }
    }

    var blockingSection: some View {
        Section(L10n.Settings.Account.Blocking.header) {
            if let snapshot = viewModel.blocking {
                switch snapshot.support {
                case .unsupported:
                    Text(L10n.Settings.Account.Blocking.unsupported)
                        .foregroundStyle(Color.Material.Text.sub)

                case .unknown:
                    blockingLoading(snapshot)

                case .supported:
                    if snapshot.ready {
                        if snapshot.jids.isEmpty {
                            Text(L10n.Settings.Account.Blocking.empty)
                                .foregroundStyle(Color.Material.Text.sub)
                        } else {
                            ForEach(snapshot.jids, id: \.self) { jid in
                                HStack {
                                    Text(jid)
                                    Spacer()
                                    Button(L10n.Settings.Account.Blocking.unblock) {
                                        Task {
                                            await viewModel.unblock(jid)
                                        }
                                    }
                                    .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
                                }
                            }
                            Button(L10n.Settings.Account.Blocking.unblockAll, role: .destructive) {
                                Task {
                                    await viewModel.unblockAll()
                                }
                            }
                            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
                        }
                    } else {
                        blockingLoading(snapshot)
                    }
                }
            } else {
                Text(L10n.Settings.Account.Blocking.unavailable)
                    .foregroundStyle(Color.Material.Text.sub)
            }

            Button(L10n.Settings.Account.Blocking.refresh) {
                Task {
                    await viewModel.refreshBlocking()
                }
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        }
    }

    var capabilitiesSection: some View {
        Section(L10n.Settings.Account.Capabilities.header) {
            if let snapshot = viewModel.capabilities {
                if snapshot.pending && !snapshot.ready {
                    ProgressView(L10n.Settings.Account.Capabilities.loading)
                } else if let error = snapshot.error, !snapshot.ready {
                    Text(error.localizedDescription)
                        .foregroundStyle(Color.Material.Text.sub)
                } else if snapshot.features.isEmpty {
                    Text(L10n.Settings.Account.Capabilities.empty)
                        .foregroundStyle(Color.Material.Text.sub)
                } else {
                    ForEach(Array(snapshot.features.enumerated()), id: \.offset) { _, feature in
                        Text(feature)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
            } else {
                Text(L10n.Settings.Account.Capabilities.unavailable)
                    .foregroundStyle(Color.Material.Text.sub)
            }
        }
    }

    func accountActionsSection(_ account: AccountRecord) -> some View {
        Section {
            Button(L10n.Settings.Account.Password.change) {
                showsPasswordSheet = true
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)

            Button(L10n.Settings.Account.History.clear, role: .destructive) {
                showsClearHistoryAlert = true
            }
            .disabled(!account.enabled || viewModel.isWorking)

            Button(L10n.Settings.Account.RemoveLocal.action, role: .destructive) {
                showsLocalRemovalAlert = true
            }
            .disabled(viewModel.isWorking || avatars.isUpdating(account.bareJID))

            Button(L10n.Settings.Account.DeleteServer.action, role: .destructive) {
                showsServerDeletionAlert = true
            }
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        } header: {
            Text(L10n.Settings.Account.Actions.header)
        } footer: {
            Text(account.bareJID.rawValue)
        }
    }

    @ViewBuilder
    func blockingLoading(_ snapshot: BlockingSnapshot) -> some View {
        if let error = snapshot.error, !snapshot.pending {
            Text(error.localizedDescription)
                .foregroundStyle(Color.Material.Text.sub)
        } else {
            ProgressView(L10n.Settings.Account.Blocking.loading)
        }
    }

    func profileAvatar(_ account: BareJID) -> some View {
        VStack(spacing: UIConstants.Spacing.default) {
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
                    title: L10n.Settings.Profile.CopyJid.confirmation
                ))
            } label: {
                HStack(spacing: UIConstants.Spacing.small) {
                    Text(account.rawValue)
                        .foregroundStyle(Color.Material.Text.sub)
                    Image(systemName: "document.on.document")
                        .foregroundStyle(Color.Material.Elements.active)
                }
                .font(.body3)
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
