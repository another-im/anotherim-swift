import Foundation
import SwiftUI
import UIKit

/// The account page (porting guide A1): what `account get` and `nick get`
/// say, saved field by field -- `account set` for the endpoint, `account
/// change_password` (XEP-0077) at the server, `nick set` as a request -- and
/// the actions of the rail menu (A8): enable, disable, remove, and the
/// XEP-0077 removal at the server.
@MainActor
final class AccountSettingsViewModel: ObservableObject {
    @Published private(set) var account: AccountRecord?
    @Published private(set) var connection: XMPPConnectionState?
    @Published var nickname = ""
    @Published private(set) var savedNickname = ""
    /// Our show and one status, and the sheet that sets them (OwnStatusSheet.swift).
    let ownStatus: OwnStatusModel
    /// Who sees our profile (`vcard visibility`); nil until read, or offline.
    @Published private(set) var visibility: ProfileVisibility?
    /// Whether the folders are one list with the account's; nil until read.
    @Published private(set) var syncsFolders: Bool?
    @Published var websocketURL = ""
    @Published private(set) var savedWebsocketURL = ""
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
        let jid = account.bareJID
        ownStatus = OwnStatusModel(
            acc: jid.rawValue,
            api: { try? appEnv.api() },
            isOnline: { await (try? appEnv.xmppRuntime())?.state(for: jid).permitsOnlineActions == true }
        )
        websocketURL = account.websocketURL
        savedWebsocketURL = account.websocketURL
    }

    deinit {
        eventsTask?.cancel()
    }

    /// The nick and the avatar are published over PEP: the session must be up.
    var canEditProfile: Bool {
        account?.enabled == true && connection?.permitsOnlineActions == true
    }

    var isOffline: Bool {
        account?.enabled == false || connection?.permitsOnlineActions == false
    }

    /// The XEP-0077 requests go to the server over the live session.
    var canUseServerControls: Bool {
        account?.enabled == true && connection?.permitsOnlineActions == true
    }

    var websocketURLError: String? {
        SignInModel.websocketURLError(for: websocketURL)
    }

    func activate() async {
        do {
            let runtime = try appEnv.xmppRuntime()
            await startEventsIfNeeded(runtime: runtime)
            await reload(runtime: runtime)
        } catch is CancellationError {
            // A cancelled task (a restarted `.task`) is not the person's error.
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Profile

    /// `nick set {acc, nick}`: a request, so the save counts as done when it replies.
    func saveNickname() async {
        let value = normalized(nickname) ?? ""
        let succeeded = await perform(requireOnline: true) { runtime in
            try await runtime.api.nickSet(self.bareJID.rawValue, nick: value)
        }
        if succeeded {
            savedNickname = value
            nickname = value
        }
    }

    func publishAvatar(_ image: UIImage) async {
        errorMessage = nil
        do {
            try await appEnv.avatars.publishAvatar(image, account: bareJID)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }

    func clearAvatar() async {
        errorMessage = nil
        do {
            try await appEnv.avatars.clearAvatar(account: bareJID)
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }

    /// `vcard set_visibility`: the nodes are configured over PEP, so online only.
    func setVisibility(_ level: ProfileVisibility) async {
        guard level != visibility else { return }
        let succeeded = await perform(requireOnline: true) { runtime in
            try await runtime.api.vcardSetVisibility(self.bareJID.rawValue, level: level.rawValue)
        }
        if succeeded { visibility = level }
    }

    // MARK: Connection settings

    /// `account set {acc, websocket_url}`; `""` means TCP. Takes effect at the next connect.
    func saveWebsocketURL() async {
        let value = websocketURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard websocketURLError == nil else { return }
        let succeeded = await perform(requireOnline: false) { runtime in
            await runtime.api.accountSet(self.bareJID.rawValue, websocketURL: value)
        }
        if succeeded {
            savedWebsocketURL = value
            websocketURL = value
            _ = try? await appEnv.reloadAccounts()
        }
    }

    /// The password kept here, without telling the server (a password changed elsewhere).
    func updateStoredPassword(_ password: String) async -> Bool {
        guard !password.isEmpty else { return false }
        return await perform(requireOnline: false) { _ in
            try await self.appEnv.updateAccountPassword(password, for: self.bareJID)
        }
    }

    /// XEP-0077 change at the server, then the stored copy.
    func changePasswordAtServer(_ password: String) async -> Bool {
        guard !password.isEmpty else { return false }
        return await perform(requireOnline: true) { runtime in
            try await runtime.api.accountChangePassword(self.bareJID.rawValue, password: password)
            try await self.appEnv.updateAccountPassword(password, for: self.bareJID)
        }
    }

    // MARK: Actions

    func setEnabled(_ enabled: Bool) async {
        _ = await perform(requireOnline: false) { _ in
            try await self.appEnv.setAccountEnabled(enabled, for: self.bareJID)
        }
        if let runtime = try? appEnv.xmppRuntime() {
            await reload(runtime: runtime)
        }
    }

    /// `message clear_history {acc}`: every chat of the account, on this device.
    func clearMessageHistory() async -> Bool {
        await perform(requireOnline: false) { runtime in
            try await runtime.api.messageClearHistory(self.bareJID.rawValue)
        }
    }

    func setSyncsFolders(_ isOn: Bool) async {
        syncsFolders = isOn
        await perform(requireOnline: false) { runtime in
            try await runtime.setFoldersSync(self.bareJID, on: isOn)
        }
        readSyncsFolders()
    }

    fileprivate func readSyncsFolders() {
        guard let sync = try? appEnv.api().sync, sync.hasReadFolders else { return }
        syncsFolders = sync.foldersApart(bareJID.rawValue) == nil
    }

    /// the folders here that only this account has
    func foldersToRemove() async -> Int {
        await (try? appEnv.xmppRuntime())?.foldersOnly(of: bareJID) ?? 0
    }

    /// Forget the account and its local cache; the server keeps it.
    func removeAccountLocally(takingFolders: Bool = false) async -> Bool {
        guard !isWorking, let account else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            try await appEnv.removeAccountLocally(account, takingFolders: takingFolders)
            return true
        } catch {
            errorMessage = XMPPError.from(error).message
            return false
        }
    }

    /// XEP-0077 `<remove/>` at the server, then the local copy.
    func deleteAccountFromServer() async -> Bool {
        guard !isWorking, let account, canUseServerControls else { return false }
        isWorking = true
        defer { isWorking = false }

        do {
            try await appEnv.unregisterAccount(account)
            return true
        } catch {
            errorMessage = XMPPError.from(error).message
            return false
        }
    }
}

private extension AccountSettingsViewModel {
    func startEventsIfNeeded(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let owner = bareJID
        let events = await runtime.events { AccountSettingsViewModel.wants($0, account: owner) }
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
            let records = try await appEnv.reloadAccounts()
            account = records.first { $0.bareJID == bareJID }
            guard generation == loadGeneration, let account else { return }
            if websocketURL == savedWebsocketURL {
                websocketURL = account.websocketURL
            }
            savedWebsocketURL = account.websocketURL
            connection = await runtime.state(for: bareJID)
            try? await runtime.api.readFolders()
            guard generation == loadGeneration else { return }
            readSyncsFolders()

            guard account.enabled else {
                clearRuntimeState()
                return
            }
            await refreshNick(runtime: runtime)
            await ownStatus.load()
            await refreshVisibility(runtime: runtime)
        } catch is CancellationError {
            // A cancelled task (a restarted `.task`) is not the person's error.
        } catch {
            errorMessage = XMPPError.from(error).message
        }
    }

    /// The kinds `handle` acts on, of this account alone, picked on the runtime.
    nonisolated static func wants(_ event: XMPPEvent, account: BareJID) -> Bool {
        guard event.account == account else { return false }
        switch event.kind {
        case .accountAdded, .accountRemoved, .accountEnabled, .accountDisabled, .connectionState:
            return true

        case .statusChanged, .presenceOwn, .authError, .connError, .disconnected:
            return true

        case .nickChanged(let jid):
            return jid.caseInsensitiveCompare(account.rawValue) == .orderedSame

        default:
            return false
        }
    }

    func handle(_ event: XMPPEvent, runtime: XMPPRuntime) async {
        switch event.kind {
        case .accountAdded, .accountRemoved, .accountEnabled, .accountDisabled:
            guard event.account == bareJID else { return }
            await reload(runtime: runtime)

        case .connectionState(let state):
            guard event.account == bareJID else { return }
            connection = state
            if case .ready = state {
                await refreshNick(runtime: runtime)
                await refreshVisibility(runtime: runtime)
                await ownStatus.load()
            }

        case .statusChanged(let status):
            guard event.account == bareJID else { return }
            ownStatus.apply(status)

        case .presenceOwn(let own):
            guard event.account == bareJID else { return }
            ownStatus.apply(own)

        case .authError, .connError, .disconnected:
            guard event.account == bareJID else { return }
            connection = await runtime.state(for: bareJID)

        case .nickChanged(let jid):
            guard event.account == bareJID, jid.caseInsensitiveCompare(bareJID.rawValue) == .orderedSame else { return }
            await refreshNick(runtime: runtime)

        default:
            break
        }
    }

    /// `nick get {acc, jid: acc}`.
    func refreshNick(runtime: XMPPRuntime) async {
        guard let nick = try? await runtime.api.nickGet(bareJID.rawValue, jid: bareJID.rawValue) else { return }
        applyNickname(nick)
    }

    func refreshVisibility(runtime: XMPPRuntime) async {
        guard let level = try? await runtime.api.vcardVisibility(bareJID.rawValue) else { return }
        visibility = ProfileVisibility(rawValue: level)
    }

    func applyNickname(_ value: String) {
        let shouldReplace = normalized(nickname) == normalized(savedNickname)
        savedNickname = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if shouldReplace {
            nickname = savedNickname
        }
    }

    @discardableResult
    func perform(
        requireOnline: Bool,
        operation: (XMPPRuntime) async throws -> Void
    ) async -> Bool {
        guard !isWorking, account != nil else { return false }
        if requireOnline, !canUseServerControls {
            errorMessage = AccountManagementError.unavailable(bareJID).localizedDescription
            return false
        }
        isWorking = true
        defer { isWorking = false }

        do {
            let runtime = try appEnv.xmppRuntime()
            try await operation(runtime)
            return true
        } catch {
            errorMessage = XMPPError.from(error).message
            return false
        }
    }

    func clearRuntimeState() {
        nickname = ""
        savedNickname = ""
        visibility = nil
    }

    func normalized(_ value: String?) -> String? {
        guard let value else { return nil }
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized.isEmpty ? nil : normalized
    }
}

/// libtacky's three levels of who sees our profile (`vcard set_visibility`).
enum ProfileVisibility: String, CaseIterable, Identifiable, Sendable {
    /// Everything for contacts only.
    case contacts
    /// The picture and the nick for everyone, the rest for contacts.
    case basic
    /// Everything for everyone.
    case `public`

    var id: String { rawValue }

    var title: String {
        switch self {
        case .contacts:
            String(localized: "Settings.Account.visibility.contacts", defaultValue: "My contacts")

        case .basic:
            String(localized: "Settings.Account.visibility.basic", defaultValue: "Name and photo for everyone")

        case .public:
            String(localized: "Settings.Account.visibility.public", defaultValue: "Everyone")
        }
    }
}
