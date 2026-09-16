import PhotosUI
import SwiftfulRouting
import SwiftUI

struct AccountSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: AccountSettingsViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isEditingStatus = false
    @State private var statusDraft = ""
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
                profileSection(account)
                presenceSection
                stuffSection(account)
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
                }
            ) {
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
                            await clearAvatar(account.bareJID)
                        }
                    }
                )
            } actions: {
                if !viewModel.canEditProfile {
                    Text(String(localized: .settingsProfileOffline))
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
        }
        .listRowBackground(Color.clear)
    }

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

    func stuffSection(_ account: AccountRecord) -> some View {
        Section(String(localized: "Security & Connection")) {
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
        Section(String(localized: "Actions")) {
            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "key")
                        .foregroundStyle(SharedStyle.Colors.Status.blue)
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .settingsAccountPasswordChange),
                role: .normal,
                trailingItem: {
                    EmptyView()
                },
                action: {
                    showsPasswordSheet = true
                }
            )
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)

            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "trash")
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .settingsAccountHistoryClear),
                role: .destructive,
                trailingItem: {
                    EmptyView()
                },
                action: {
                    showsClearHistoryAlert = true
                }
            )
            .disabled(!account.enabled || viewModel.isWorking)

            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "person.badge.minus")
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .settingsAccountRemoveLocalAction),
                role: .destructive,
                trailingItem: {
                    EmptyView()
                },
                action: {
                    showsLocalRemovalAlert = true
                }
            )
            .disabled(viewModel.isWorking || avatars.isUpdating(account.bareJID))

            SharedListAttributedRow(
                leadingItem: {
                    Image(systemName: "person.fill.xmark")
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                        .font(SharedStyle.Fonts.head2semibold)
                },
                title: String(localized: .settingsAccountDeleteServerAction),
                role: .destructive,
                trailingItem: {
                    EmptyView()
                },
                action: {
                    showsServerDeletionAlert = true
                }
            )
            .disabled(!viewModel.canUseServerControls || viewModel.isWorking)
        }
    }

    func beginStatusEditing() {
        statusDraft = viewModel.savedStatusMessage
        isEditingStatus = true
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
