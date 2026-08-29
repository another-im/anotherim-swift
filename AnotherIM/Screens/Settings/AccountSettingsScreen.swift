import PhotosUI
import SwiftfulRouting
import SwiftUI

struct AccountSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @EnvironmentObject private var avatars: AvatarService
    @StateObject private var viewModel: AccountSettingsViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showsRemovalAlert = false

    init(viewModel: AccountSettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            if let account = viewModel.account {
                avatarSection(account)
                nicknameSection
                removeSection(account)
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
        .alert(
            L10n.Settings.Accounts.Remove.title,
            isPresented: $showsRemovalAlert
        ) {
            Button(L10n.Global.cancel, role: .cancel) {}
            Button(L10n.Settings.Accounts.Remove.action, role: .destructive) {
                Task {
                    guard await viewModel.removeAccount() else { return }
                    if env.rootState == .main {
                        router.dismissScreen()
                    }
                }
            }
        } message: {
            Text(viewModel.account?.bareJID.rawValue ?? "")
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

    func removeSection(_ account: AccountRecord) -> some View {
        Section {
            Button(L10n.Settings.Accounts.Remove.action, role: .destructive) {
                showsRemovalAlert = true
            }
            .disabled(viewModel.isWorking || avatars.isUpdating(account.bareJID))
        } footer: {
            Text(account.bareJID.rawValue)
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
}

@MainActor
final class AccountSettingsViewModel: ObservableObject {
    @Published private(set) var account: AccountRecord?
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published var nickname = ""
    @Published private(set) var savedNickname = ""
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    private let appEnv: AppEnvironment
    private let bareJID: BareJID
    private var eventsTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var nickRefreshRequested = false

    init(appEnv: AppEnvironment, account: AccountRecord) {
        self.appEnv = appEnv
        bareJID = account.bareJID
        self.account = account
    }

    deinit {
        eventsTask?.cancel()
    }

    var canEditProfile: Bool {
        account?.enabled == true && connection.permitsOnlineActions
    }

    var canSaveNickname: Bool {
        canEditProfile && normalized(nickname) != normalized(savedNickname)
    }

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            await reload(runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveNickname() async {
        let value = normalized(nickname) ?? ""
        let succeeded = await perform { runtime, clientID in
            let operationID = try await runtime.setNick(
                value.isEmpty ? nil : value,
                account: self.bareJID
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        if succeeded {
            savedNickname = value
            nickname = value
        }
    }

    func removeAccount() async -> Bool {
        guard !isWorking, let account else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            try await appEnv.removeAccount(account)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }
}

private extension AccountSettingsViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let events = await runtime.events()
        eventsTask = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event, runtime: runtime)
            }
            self?.eventsTask = nil
        }
    }

    func reload(runtime: XMPPRuntime) async {
        loadGeneration &+= 1
        let generation = loadGeneration

        do {
            account = try await appEnv.accounts().first { $0.bareJID == bareJID }
            guard generation == loadGeneration, let account else { return }
            connection = await runtime.state(for: bareJID)
            guard generation == loadGeneration else { return }

            guard account.enabled else {
                clearProfile()
                return
            }

            if let nick = try? await runtime.nickSnapshot(for: bareJID, account: bareJID) {
                applyNickname(nick.value)
            }
            if connection.permitsOnlineActions {
                await refreshNickIfNeeded(runtime: runtime)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == bareJID else { return }

        if event.kind.affectsConnectionState {
            connection = await runtime.state(for: bareJID)
            if connection.permitsOnlineActions {
                await refreshNickIfNeeded(runtime: runtime)
            }
        }

        switch event.kind {
        case .nickChanged(let nick) where nick.jid == bareJID:
            applyNickname(nick.value)

        default:
            break
        }
    }

    func refreshNickIfNeeded(runtime: XMPPRuntime) async {
        guard !nickRefreshRequested else { return }
        if (try? await runtime.fetchNick(bareJID, account: bareJID)) != nil {
            nickRefreshRequested = true
        }
    }

    func applyNickname(_ value: String?) {
        let shouldReplace = normalized(nickname) == normalized(savedNickname)
        savedNickname = value ?? ""
        if shouldReplace {
            nickname = savedNickname
        }
    }

    @discardableResult
    func perform(
        operation: (XMPPRuntime, XMPPClientID) async throws -> Void
    ) async -> Bool {
        guard !isWorking, canEditProfile else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            guard let clientID = await runtime.clientID(for: bareJID) else {
                throw AccountManagementError.unavailable(bareJID)
            }
            try await operation(runtime, clientID)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func clearProfile() {
        nickname = ""
        savedNickname = ""
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}
