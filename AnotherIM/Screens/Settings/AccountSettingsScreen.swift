import PhotosUI
import SwiftfulRouting
import SwiftUI
import UIKit

struct AccountSettingsScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: AccountSettingsViewModel
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var showsRemovalAlert = false

    init(viewModel: AccountSettingsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Form {
            if let account = viewModel.account {
                profileSection(account)
                encryptionSection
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
    func profileSection(_ account: AccountRecord) -> some View {
        Section(L10n.Settings.Profile.edit) {
            HStack {
                Spacer()
                profileAvatar(account.bareJID)
                Spacer()
            }
            .listRowBackground(Color.clear)

            if !viewModel.canEditProfile {
                Text(L10n.Settings.Profile.offline)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)
            }

            TextField(L10n.Settings.Profile.fullName, text: $viewModel.fullName)
                .textInputAutocapitalization(.words)
                .disabled(!viewModel.canEditProfile || viewModel.isWorking)

            TextField(L10n.Settings.Profile.nickname, text: $viewModel.nickname)
                .textInputAutocapitalization(.words)
                .disabled(!viewModel.canEditProfile || viewModel.isWorking)

            PhotosPicker(selection: $selectedPhoto, matching: .images) {
                Label(L10n.Settings.Profile.setAvatar, systemImage: "photo")
            }
            .disabled(!viewModel.canEditProfile || viewModel.isWorking)

            if viewModel.avatar != nil {
                Button(L10n.Settings.Profile.clearAvatar, role: .destructive) {
                    Task {
                        await viewModel.clearAvatar()
                    }
                }
                .disabled(!viewModel.canEditProfile || viewModel.isWorking)
            }

            Button(L10n.Global.save) {
                Task {
                    await viewModel.saveProfile()
                }
            }
            .disabled(!viewModel.canEditProfile || viewModel.isWorking)
        }
    }

    var encryptionSection: some View {
        Section {
            Picker(
                L10n.Settings.Encryption.policy,
                selection: Binding(
                    get: { viewModel.omemoGlobalPolicy },
                    set: { policy in
                        Task {
                            await viewModel.setOMEMOGlobalPolicy(policy)
                        }
                    }
                )
            ) {
                ForEach(OMEMOPolicy.allCases) { policy in
                    Text(policy.title).tag(policy)
                }
            }
            .disabled(!viewModel.canEditProfile || viewModel.isWorking)
        } header: {
            Text(L10n.Settings.Encryption.header)
        } footer: {
            Text(L10n.Settings.Encryption.footer)
        }
    }

    func removeSection(_ account: AccountRecord) -> some View {
        Section {
            Button(L10n.Settings.Accounts.Remove.action, role: .destructive) {
                showsRemovalAlert = true
            }
            .disabled(viewModel.isWorking)
        } footer: {
            Text(account.bareJID.rawValue)
        }
    }

    func profileAvatar(_ account: BareJID) -> some View {
        VStack(spacing: UIConstants.Spacing.default) {
            SharedAvatarView(
                iconType: avatarIcon(account),
                iconSize: .large
            )

            Button {
                UIPasteboard.general.string = account.rawValue
                router.showStatusToast(.normal(
                    iconName: "document.on.document",
                    title: L10n.Settings.Profile.CopyJid.confirmation
                ))
            } label: {
                HStack(spacing: UIConstants.Spacing.default) {
                    Text(account.rawValue)
                        .foregroundStyle(Color.Material.Text.sub)
                    Image(systemName: "document.on.document")
                        .foregroundStyle(Color.Material.Elements.active)
                }
                .font(.body3)
            }
        }
    }

    func avatarIcon(_ account: BareJID) -> SharedListRowIconType {
        guard
            let data = viewModel.avatar?.data,
            let image = UIImage(data: data)
        else {
            return .charCircle(account.rawValue)
        }
        return .image(Image(uiImage: image), .clear)
    }

    func importAvatar(_ item: PhotosPickerItem) async {
        defer { selectedPhoto = nil }

        do {
            guard
                let data = try await item.loadTransferable(type: Data.self),
                let image = UIImage(data: data),
                let cgImage = image.cgImage,
                let pngData = image.pngData()
            else {
                throw CocoaError(.fileReadCorruptFile)
            }

            await viewModel.setAvatar(
                data: pngData,
                mimeType: "image/png",
                width: UInt32(cgImage.width),
                height: UInt32(cgImage.height)
            )
        } catch {
            viewModel.errorMessage = error.localizedDescription
        }
    }
}

@MainActor
final class AccountSettingsViewModel: ObservableObject {
    @Published private(set) var account: AccountRecord?
    @Published private(set) var connection: XMPPConnectionState = .stopped
    @Published private(set) var avatar: AvatarSnapshot?
    @Published var fullName = ""
    @Published var nickname = ""
    @Published private(set) var omemoGlobalPolicy = OMEMOPolicy.requireEncrypted
    @Published private(set) var isWorking = false
    @Published var errorMessage: String?

    private let appEnv: AppEnvironment
    private let bareJID: BareJID
    private var eventsTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0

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

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            await reload(runtime: runtime)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveProfile() async {
        await perform { runtime, clientID in
            let nickOperation = try await runtime.setNick(
                self.nickname.nilIfEmpty,
                account: self.bareJID
            )
            _ = try await runtime.waitForCompletion(nickOperation, clientID: clientID)

            let vCardOperation = try await runtime.setVCard(
                VCardUpdate(
                    fullName: self.fullName.nilIfEmpty,
                    nickname: self.nickname.nilIfEmpty
                ),
                account: self.bareJID
            )
            _ = try await runtime.waitForCompletion(vCardOperation, clientID: clientID)
        }
    }

    func setAvatar(data: Data, mimeType: String, width: UInt32, height: UInt32) async {
        await perform { runtime, clientID in
            let operationID = try await runtime.setAvatar(
                AvatarPublish(
                    data: data,
                    mimeType: mimeType,
                    width: width,
                    height: height
                ),
                account: self.bareJID
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
    }

    func clearAvatar() async {
        let succeeded = await perform { runtime, clientID in
            let operationID = try await runtime.clearAvatar(account: self.bareJID)
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        if succeeded {
            avatar = nil
        }
    }

    func setOMEMOGlobalPolicy(_ policy: OMEMOPolicy) async {
        let succeeded = await perform { runtime, clientID in
            let operationID = try await runtime.setOMEMOGlobalPolicy(
                policy,
                account: self.bareJID
            )
            _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
        }
        if succeeded {
            omemoGlobalPolicy = policy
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

            let vCard = try? await runtime.vCardSnapshot(for: bareJID, account: bareJID)
            let avatar = try? await runtime.avatarSnapshot(for: bareJID, account: bareJID)
            let policy = try? await runtime.omemoGlobalPolicy(for: bareJID)
            guard generation == loadGeneration else { return }

            self.avatar = avatar
            omemoGlobalPolicy = policy ?? .requireEncrypted
            fullName = vCard?.fullName ?? ""
            nickname = vCard?.nickname ?? ""

            if connection == .ready {
                _ = try? await runtime.fetchVCard(bareJID, account: bareJID)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        guard event.account == bareJID else { return }

        if event.kind.affectsConnectionState {
            connection = await runtime.state(for: bareJID)
        }

        switch event.kind {
        case .nickChanged(let nick) where nick.jid == bareJID:
            nickname = nick.value ?? ""

        case .avatarChanged(let jid, let value) where jid == bareJID:
            avatar = value

        case .vCardChanged(let jid, let value) where jid == bareJID:
            fullName = value?.fullName ?? ""
            nickname = value?.nickname ?? nickname

        case .omemoDialogsInvalidated:
            if let policy = try? await runtime.omemoGlobalPolicy(for: bareJID) {
                omemoGlobalPolicy = policy
            }

        default:
            break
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
        avatar = nil
        omemoGlobalPolicy = .requireEncrypted
        fullName = ""
        nickname = ""
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
