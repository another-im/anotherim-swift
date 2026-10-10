import LocalAuthentication
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Environment
/// The app's one object over the backend: starts it, keeps the root state
/// (the storage gate, the PIN, the welcome screen), owns the services the
/// screens share (calls, attachments, avatars) and does what needs the
/// whole app rather than one screen -- push registration, the scene phase,
/// the network monitor, the mute mirror for the notification extension.
///
/// The backend is Tacky (TACKY-MIGRATION.md §2): one process-wide store that
/// holds every account, its history and its keys. The app's own SQLCipher
/// vault of before is gone; the PIN drives the backend's keyring instead
/// (`storage encrypt -pin`, `set_pin -deviceKey`, `unlock`), with the 32
/// bytes of `AppDeviceKey` as the second factor and as the `device` slot a
/// biometric prompt or a VoIP wake opens the store with.
@MainActor
final class AppEnvironment: ObservableObject {
    @Published private(set) var rootState: RootState
    @Published private(set) var accountsRevision: UInt64 = 0
    @Published private(set) var clientScopeRevision: UInt64 = 0
    @Published private(set) var privacySettings: AppPrivacySettings
    @Published private(set) var interfaceSettings: AppInterfaceSettings
    @Published private(set) var attachmentSettings: AppAttachmentSettings
    @Published private(set) var avatars: AvatarService
    /// The backend's storage state, once read.
    @Published private(set) var storageStatus: StorageStatus?
    /// What the lock screen may offer, read while locked.
    @Published private(set) var lockInfo: StorageLockInfo?
    /// Every configured account, as last read from the backend.
    @Published private(set) var accounts: [AccountRecord] = []
    /// The refused certificate the root screen asks about now (CERTPIN,
    /// Features/Certificates); the rest wait in `certificateQueue`.
    @Published private(set) var pendingCertificate: UntrustedCertificate?
    var certificateQueue: [UntrustedCertificate] = []

    let logger: AppLogger
    private var bootstrapTask: Task<Void, Never>?
    private var runtimeEventTask: Task<Void, Never>?
    /// The push targets of every account (`AppPushRegistrar`).
    let push: AppPushRegistrar
    /// The chat a tapped notice asks to open, for the main screen.
    let notificationRoute = AppNotificationRoute()

    private let runtime: XMPPRuntime?
    private let callKit: CallKitController
    private(set) var calls: CallsModel?
    private let runtimeCreationError: Error?
    private let attachmentCreationError: Error?
    private let attachments: AttachmentService?
    private var networkChangeMonitor: NetworkChangeMonitor?
    private var isForeground = false
    private var muteMirror = AppMuteMirror.load()
    /// Whether the person has passed the PIN (or Face ID) since the store
    /// was last locked. Kept apart from the store's own state (review
    /// 2026-09-29, H2): a VoIP wake opens the store with the device key
    /// alone, so the calls can ring, and that must not open the app -- the
    /// UI stays behind the lock screen until someone passes it.
    private(set) var pinGatePassed = false
    /// While the person's own unlock runs: the `storage <Locked>` its relock
    /// causes (`relockForThePerson`) must not undo what it is about to pass.
    private var personUnlocking = false
    /// When the person last left an open app for the background: the app's
    /// auto-lock counts from here (`autolockIfAway`). A continuous clock, so
    /// neither a sleep nor a change of the wall clock shortens the delay.
    private var backgroundedAt: ContinuousClock.Instant?

    private init(rootState: RootState, runtime: XMPPRuntime?, runtimeCreationError: Error?, logger: AppLogger) {
        self.rootState = rootState
        self.logger = logger
        self.runtime = runtime
        push = AppPushRegistrar(logger: logger)
        let callKit = CallKitController()
        self.callKit = callKit
        avatars = AvatarService(runtime: runtime, logger: logger)
        privacySettings = AppPrivacySettings.load()
        interfaceSettings = AppInterfaceSettings.load()
        let attachmentSettings = AppAttachmentSettings.load()
        self.attachmentSettings = attachmentSettings
        calls = runtime.map { CallsModel(runtime: $0, logger: logger, callKit: callKit) }
        self.runtimeCreationError = runtimeCreationError
        do {
            guard let runtime else {
                throw runtimeCreationError ?? XMPPError.notRunning
            }
            let attachmentStore = try AttachmentStore(rootURL: AppSharedPaths.attachmentsRootURL())
            attachmentCreationError = nil
            attachments = AttachmentService(
                runtime: runtime,
                logger: logger,
                store: attachmentStore,
                automaticDownloadPolicy: attachmentSettings.automaticDownloadPolicy
            )
        } catch {
            attachmentCreationError = error
            attachments = nil
        }

        if runtime != nil {
            let attachments = attachments
            networkChangeMonitor = NetworkChangeMonitor(
                onState: { state in
                    let network: AttachmentAutomaticDownloadNetwork
                    if state.interfaces & NetworkPathState.cellular != 0 {
                        network = .cellular
                    } else if state.interfaces & (NetworkPathState.wifi | NetworkPathState.wiredEthernet) != 0 {
                        network = .wifi
                    } else {
                        network = .cellular
                    }
                    Task {
                        await attachments?.setAutomaticDownloadNetwork(network)
                    }
                },
                onChange: { [weak self] change in
                    Task { @MainActor [weak self] in
                        await self?.handleNetworkPathChange(change)
                    }
                }
            )
        }
        // A call answered on the lock screen opens the store, and its end
        // locks it again (`unlockToAnswer`).
        calls?.openStoreToAnswer = { [weak self] in await self?.unlockToAnswer() ?? false }
        calls?.onCallOver = { [weak self] in await self?.relockAfterBackgroundWake() }
    }

    static func makeDefault() -> AppEnvironment {
        let logger = AppEnvironment.makeLogger()
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PLAYGROUNDS"] == "1" {
            let error = XMPPError.notRunning
            return AppEnvironment(
                rootState: .failed("Preview"),
                runtime: nil,
                runtimeCreationError: error,
                logger: logger
            )
        }
        do {
            let didReset = try AppSharedPaths.prepareCurrentStorage()
            if didReset {
                AppDeviceKey.reset()
                logger.log("[bootstrap]", .info, "storage generation changed: the old app's files were removed")
            }
            let runtime = try XMPPRuntime.library(logger: logger, clientForm: TackyConfiguration.clientForm)
            return AppEnvironment(
                rootState: .loading,
                runtime: runtime,
                runtimeCreationError: nil,
                logger: logger
            )
        } catch {
            return AppEnvironment(
                rootState: .failed(error.localizedDescription),
                runtime: nil,
                runtimeCreationError: error,
                logger: logger
            )
        }
    }

    /// For XCTest: an environment over a `FakeTransport`.
    static func makeForTesting(transport: any TackyTransport) -> AppEnvironment {
        let logger = AppEnvironment.makeLogger()
        return AppEnvironment(
            rootState: .loading,
            runtime: XMPPRuntime(logger: logger, transport: transport),
            runtimeCreationError: nil,
            logger: logger
        )
    }

    func xmppRuntime() throws -> XMPPRuntime {
        guard let runtime else {
            throw runtimeCreationError ?? XMPPError.notRunning
        }
        return runtime
    }

    /// The typed API, for a screen that sends frames itself.
    func api() throws -> TackyAPI {
        try xmppRuntime().api
    }

    func attachmentService() throws -> AttachmentService {
        guard let attachments else {
            throw attachmentCreationError ?? runtimeCreationError ?? XMPPError.notRunning
        }
        return attachments
    }
}

// MARK: - Privacy settings
extension AppEnvironment {
    /// XEP-0184 and XEP-0333: the backend sends receipts and markers while
    /// `send_chat_markers` is on (unset is on).
    func setDeliveryReceiptsEnabled(_ enabled: Bool) async {
        privacySettings.deliveryReceipts = enabled
        privacySettings.save()
        await runtime?.api.settingSet("send_chat_markers", value: enabled ? "1" : "0")
    }

    /// XEP-0085: the backend sends chat states while `send_chat_states` is on.
    func setTypingStatusEnabled(_ enabled: Bool) async {
        privacySettings.typingStatus = enabled
        privacySettings.save()
        await runtime?.api.settingSet("send_chat_states", value: enabled ? "1" : "0")
    }

    func setCallsFromUnknownEnabled(_ enabled: Bool) {
        privacySettings.callsFromUnknown = enabled
        privacySettings.save()
        calls?.setCallsFromUnknownEnabled(enabled)
    }
}

// MARK: - Interface settings
extension AppEnvironment {
    func setChatAutofocusEnabled(_ enabled: Bool) {
        interfaceSettings.chatAutofocus = enabled
        interfaceSettings.save()
    }
}

// MARK: - Attachment settings
extension AppEnvironment {
    func setAttachmentAutomaticDownloadEnabled(_ enabled: Bool) async {
        attachmentSettings.automaticDownload = enabled
        attachmentSettings.save()
        await applyAttachmentDownloadPolicy()
    }

    func setAttachmentAccessFromFilesEnabled(_ enabled: Bool) {
        attachmentSettings.accessFromFiles = enabled
        attachmentSettings.save()
    }

    func setAttachmentWifiDownloadLimit(_ megabytes: Int) async {
        attachmentSettings.wifiLimitMegabytes = clampedAttachmentLimit(megabytes)
        attachmentSettings.save()
        await applyAttachmentDownloadPolicy()
    }

    func setAttachmentCellularDownloadLimit(_ megabytes: Int) async {
        attachmentSettings.cellularLimitMegabytes = clampedAttachmentLimit(megabytes)
        attachmentSettings.save()
        await applyAttachmentDownloadPolicy()
    }

    private func clampedAttachmentLimit(_ megabytes: Int) -> Int {
        min(
            max(megabytes, AppAttachmentSettings.minimumLimitMegabytes),
            AppAttachmentSettings.maximumLimitMegabytes
        )
    }

    private func applyAttachmentDownloadPolicy() async {
        await attachments?.setAutomaticDownloadPolicy(
            attachmentSettings.automaticDownloadPolicy
        )
    }
}

// MARK: - Bootstrap
extension AppEnvironment {
    func bootstrap() async {
        if let bootstrapTask {
            await bootstrapTask.value
            return
        }
        guard rootState == .loading else { return }

        let task = Task { @MainActor in
            do {
                guard let runtime else {
                    throw runtimeCreationError ?? XMPPError.notRunning
                }
                await attachments?.start()
                calls?.setCallsFromUnknownEnabled(privacySettings.callsFromUnknown)
                calls?.start()
                try await runtime.start()
                avatars.start()
                startRuntimeEventConsumer(runtime: runtime)
                await refreshAppState()
            } catch {
                await calls?.stop()
                rootState = .failed(error.localizedDescription)
            }
        }
        bootstrapTask = task
        await task.value
        bootstrapTask = nil
    }

    /// Retry from the failure screen. A backend that died (`backend Dead`)
    /// is replaced first: bootstrapping over it asked the dead one again.
    func retryBootstrap() async {
        if let runtime, await runtime.isStarted, !(await runtime.isBackendRunning) {
            pinGatePassed = false
            do {
                try await runtime.restartBackend()
            } catch {
                rootState = .failed(error.localizedDescription)
                return
            }
        }
        rootState = .loading
        await bootstrap()
    }
}

// MARK: - App state
extension AppEnvironment {
    /// Read the storage gate and the accounts, and choose the root screen.
    func refreshAppState() async {
        let wasOpen = isStoreOpen
        do {
            rootState = try await resolveRootState()
        } catch {
            rootState = .failed(error.localizedDescription)
        }
        if !wasOpen, isStoreOpen {
            await storeOpened()
        }
    }

    /// The backend builds its log, setting, account and conn modules when the
    /// store opens; a frame for one of them before that is a Tcl bgerror
    /// ("delegates method ... to undefined component"), and is lost.
    private var isStoreOpen: Bool {
        storageStatus?.isOpen == true
    }

    /// What a closed store could not take: the backend's log level, the
    /// privacy settings, and for an app on screen the sessions' resume and
    /// XEP-0352 state.
    private func storeOpened() async {
        guard let runtime else { return }
        #if DEBUG
            // The backend logs warnings only by default; a debug build wants
            // its MAM pages and OMEMO decisions in the console.
            await runtime.api.logSetLevel("debug")
        #endif
        await runtime.api.settingSet("send_chat_states", value: privacySettings.typingStatus ? "1" : "0")
        await runtime.api.settingSet("send_chat_markers", value: privacySettings.deliveryReceipts ? "1" : "0")
        if isForeground {
            await runtime.resumeAccounts()
            await runtime.setApplicationActive(true)
        }
    }

    private func resolveRootState() async throws -> RootState {
        let runtime = try xmppRuntime()
        var status = try await runtime.api.storageStatus()
        // The gate's migrations are the desktop clients' (Preferences asks for
        // one, the next start does it); this app never asks, so a pending
        // marker is a leftover and is dropped.
        if status == .pendingEncrypt || status == .pendingDecrypt {
            try? await runtime.api.storageCancelPending()
            status = try await runtime.api.storageStatus()
        }
        storageStatus = status
        switch status {
        case .plaintext:
            // A fresh install: the PIN is set first, and it encrypts the store.
            lockInfo = nil
            return .setupPin

        case .locked:
            lockInfo = try? await runtime.api.storageLockInfo()
            return .locked

        case .unlocked:
            // Opened by a background wake, not by the person: the lock
            // screen stays (H2).
            guard pinGatePassed else {
                lockInfo = try? await runtime.api.storageLockInfo()
                return .locked
            }
            lockInfo = nil
            let accounts = try await runtime.accounts()
            self.accounts = accounts
            let availability = AccountsAvailability(accounts: accounts)
            return availability == .someEnabled ? .main : .welcome(availability)

        case .pendingEncrypt, .pendingDecrypt, .other:
            throw XMPPError(.internalError, "Unexpected storage state: \(status)")
        }
    }
}

// MARK: - PIN and the storage gate
extension AppEnvironment {
    /// A fresh install: encrypt the store under the PIN, bind the PIN slot
    /// to this device's key, and add the device slot for biometrics and
    /// background wakes. Returns the error text, or nil.
    @discardableResult
    func setupPin(_ pin: String) async -> String? {
        do {
            let runtime = try xmppRuntime()
            let deviceKey = try AppDeviceKey.loadOrCreate()
            try await runtime.api.storageEncrypt(pin: pin)
            try await runtime.api.storageSetPin(pin, deviceKey: deviceKey)
            try await runtime.api.storageSetDeviceKey(deviceKey)
            try? await runtime.api.storageSetAutolock(seconds: 0)
            pinGatePassed = true
            await onUnlocked()
            return nil
        } catch {
            logger.log("[storage]", .error, "PIN setup failed", ["error": error.localizedDescription])
            await refreshAppState()
            return XMPPError.from(error).message
        }
    }

    /// Open the locked store with the PIN. Returns the error text, or nil.
    @discardableResult
    func unlock(pin: String) async -> String? {
        personUnlocking = true
        defer { personUnlocking = false }
        do {
            let runtime = try xmppRuntime()
            if let refusal = try await relockForThePerson(runtime) {
                return refusal
            }
            let info = try await runtime.api.storageLockInfo()
            let deviceKey = info.hardware.contains("pin") ? try AppDeviceKey.load() : nil
            try await runtime.api.storageUnlock(pin: pin, deviceKey: deviceKey)
            pinGatePassed = true
            await onUnlocked()
            return nil
        } catch {
            logger.log("[storage]", .warn, "unlock failed", ["error": error.localizedDescription])
            return XMPPError.from(error).message
        }
    }

    /// Whether the device slot exists and the device can prompt for biometrics.
    var canUnlockWithBiometrics: Bool {
        guard lockInfo?.hasDeviceSlot == true else { return false }
        var error: NSError?
        return LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    /// Face ID / Touch ID, then the device slot. Returns the error text, or nil.
    @discardableResult
    func unlockWithBiometrics() async -> String? {
        let context = LAContext()
        personUnlocking = true
        defer { personUnlocking = false }
        do {
            let reason = String(localized: "PinCode.biometrics.reason", defaultValue: "Unlock another.im")
            let granted = try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            guard granted else { return String(localized: .pinCodeWrong) }
            let runtime = try xmppRuntime()
            guard let deviceKey = try AppDeviceKey.load() else { return String(localized: .pinCodeWrong) }
            if let refusal = try await relockForThePerson(runtime) {
                return refusal
            }
            try await runtime.api.storageUnlock(deviceKey: deviceKey)
            pinGatePassed = true
            await onUnlocked()
            return nil
        } catch {
            logger.log("[storage]", .warn, "biometric unlock failed", ["error": error.localizedDescription])
            return XMPPError.from(error).message
        }
    }

    /// The store a background wake opened is locked again before the person
    /// unlocks it, since only an unlock checks the PIN -- unless a call is
    /// live on it, which locking would drop: then the words to show, and
    /// the store stays as it is until the call ends. Nil when the store was
    /// locked already or has been locked now.
    private func relockForThePerson(_ runtime: XMPPRuntime) async throws -> String? {
        guard try await runtime.api.storageStatus() == .unlocked else { return nil }
        if calls?.hasLiveCall == true {
            return String(localized: "PinCode.callLive", defaultValue: "A call is on. Unlock when it has ended.")
        }
        try await runtime.api.storageLock()
        return nil
    }

    /// A store a background wake opened, with nobody past the lock screen
    /// and no call on it any more, is locked again: at rest it is as locked
    /// as it was before the call came (H2).
    private func relockAfterBackgroundWake() async {
        guard !pinGatePassed, calls?.hasLiveCall != true, let runtime,
              (try? await runtime.api.storageStatus()) == .unlocked
        else { return }
        do {
            try await runtime.api.storageLock()
        } catch {
            logger.log("[storage]", .error, "relock after a background wake failed", ["error": error.localizedDescription])
        }
    }

    /// Open the store without the person, for a wake in the background.
    /// `pinGatePassed` is left as it is: the UI does not open with it.
    private func unlockInBackground() async throws {
        let runtime = try xmppRuntime()
        let status = try await runtime.api.storageStatus()
        guard status == .locked else { return }
        guard let deviceKey = try AppDeviceKey.load() else {
            throw XMPPError(.notFound, "No device key for a background unlock.")
        }
        try await runtime.api.storageUnlock(deviceKey: deviceKey)
        accounts = try await runtime.accounts()
    }

    private func onUnlocked() async {
        clientScopeRevision &+= 1
        await refreshAppState()
        if let runtime {
            await runtime.pullStates(accounts.filter(\.enabled).map(\.bareJID))
        }
        await syncPushRegistrations()
    }

    /// Lock now: the backend drops every session and the key.
    func lock() async {
        pinGatePassed = false
        await attachments?.lock()
        await calls?.terminateActiveCall()
        do {
            try await runtime?.api.storageLock()
        } catch {
            logger.log("[storage]", .error, "lock failed", ["error": error.localizedDescription])
        }
        avatars.removeAll()
        await refreshAppState()
        clientScopeRevision &+= 1
    }

    /// Forgot the PIN: destroy the store -- every account, its history and
    /// its keys on this phone; the accounts stay on their servers -- and
    /// forget the device key its PIN slot was bound to, so the app starts
    /// over at the PIN setup. The way out of a store no PIN opens, such as
    /// one restored onto another phone from a backup made before the profile
    /// was kept out of backups (review 2026-09-29, M3); `storage destroy`
    /// had no caller. Returns the error text, or nil.
    @discardableResult
    func resetStore() async -> String? {
        do {
            let runtime = try xmppRuntime()
            await calls?.terminateActiveCall()
            try await runtime.api.storageDestroy()
            AppDeviceKey.reset()
            AppPinPolicy.recordSuccess()
            pinGatePassed = false
            accounts = []
            avatars.removeAll()
            muteMirror = AppMuteMirror()
            try? muteMirror.save()
            clientScopeRevision &+= 1
            accountsRevision &+= 1
            await refreshAppState()
            return nil
        } catch {
            logger.log("[storage]", .error, "store reset failed", ["error": error.localizedDescription])
            return XMPPError.from(error).message
        }
    }

    /// The auto-lock delay, kept by the backend and run by the app
    /// (`autolockIfAway`): 0 turns it off.
    func setAutolock(seconds: Int) async -> String? {
        do {
            try await runtime?.api.storageSetAutolock(seconds: seconds)
            return nil
        } catch {
            return XMPPError.from(error).message
        }
    }
}

// MARK: - Account management
extension AppEnvironment {
    /// Every configured account, re-read from the backend.
    func reloadAccounts() async throws -> [AccountRecord] {
        let runtime = try xmppRuntime()
        let accounts = try await runtime.accounts()
        self.accounts = accounts
        return accounts
    }

    /// Every configured account, as last read (`reloadAccounts` for a fresh copy).
    func accounts() async throws -> [AccountRecord] {
        if accounts.isEmpty {
            return try await reloadAccounts()
        }
        return accounts
    }

    func ensureAccountCanBeAdded(_ bareJID: BareJID) async throws {
        let runtime = try xmppRuntime()
        guard try await runtime.containsAccount(bareJID) == false else {
            throw AccountManagementError.alreadyExists(bareJID)
        }
    }

    /// Sign in: add and enable, wait for the first verdict. Throws the
    /// backend's reason; the account is removed again on failure.
    func login(_ bareJID: BareJID, password: String, websocketURL: String? = nil) async throws {
        let runtime = try xmppRuntime()
        try await runtime.login(bareJID, password: password, websocketURL: websocketURL)
        await accountsDidChange(bareJID)
    }

    /// Sign in with a device-link code (`xmpp:…?login`); answers the JID.
    func loginFromUri(_ uri: String) async throws -> BareJID {
        let runtime = try xmppRuntime()
        let jid = try await runtime.loginFromUri(uri)
        await accountsDidChange(jid)
        return jid
    }

    /// An account that just signed up or was handed over by a broker: stored
    /// and enabled without waiting (a bad password comes back as an event).
    func addAccount(_ bareJID: BareJID, password: String, websocketURL: String? = nil) async throws {
        let runtime = try xmppRuntime()
        try await ensureAccountCanBeAdded(bareJID)
        await runtime.addAccount(bareJID, password: password, websocketURL: websocketURL)
        await accountsDidChange(bareJID)
    }

    private func accountsDidChange(_ bareJID: BareJID) async {
        await attachments?.resumeAccount(bareJID)
        await publishAccountsChange()
        await syncPushRegistration(for: bareJID, force: true)
    }

    func updateAccountPassword(_ password: String, for bareJID: BareJID) async throws {
        let runtime = try xmppRuntime()
        await runtime.api.accountSet(bareJID.rawValue, password: password)
        await publishAccountsChange()
    }

    func setAccountEnabled(_ enabled: Bool, for bareJID: BareJID) async throws {
        let runtime = try xmppRuntime()
        if enabled {
            await attachments?.resumeAccount(bareJID)
            await runtime.setAccountEnabled(true, for: bareJID)
        } else {
            if calls?.activeAccount == bareJID {
                await calls?.terminateActiveCall()
            }
            await disablePushRegistration(for: bareJID)
            await runtime.setAccountEnabled(false, for: bareJID)
            await attachments?.suspendAccount(bareJID)
        }
        await publishAccountsChange()
    }

    /// Forget the account here; the server keeps it.
    func removeAccountLocally(_ account: AccountRecord) async throws {
        let runtime = try xmppRuntime()
        if calls?.activeAccount == account.bareJID {
            await calls?.terminateActiveCall()
        }
        await disablePushRegistration(for: account.bareJID)
        await attachments?.suspendAccount(account.bareJID)
        await runtime.removeAccount(account.bareJID)
        await attachments?.removeAccount(account.bareJID)
        avatars.removeAccount(account.bareJID)
        muteMirror.accounts[account.bareJID.rawValue] = nil
        try? muteMirror.save()
        await publishAccountsChange()
    }

    /// Delete the account at the server (XEP-0077), then forget it here.
    func unregisterAccount(_ account: AccountRecord) async throws {
        let runtime = try xmppRuntime()
        try await runtime.api.accountUnregister(account.bareJID.rawValue)
        try await removeAccountLocally(account)
    }

    private func publishAccountsChange() async {
        _ = try? await reloadAccounts()
        accountsRevision &+= 1
        await refreshAppState()
    }
}

// MARK: - Push notifications
extension AppEnvironment {
    func bootstrapPushNotifications() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .sound, .badge]
            )
            logger.log("[push]", .trace, "notification authorization completed", ["granted": String(granted)])
        } catch {
            logger.log("[push]", .error, "notification authorization failed", ["error": String(describing: error)])
        }
        UIApplication.shared.registerForRemoteNotifications()
        logger.log("[push]", .trace, "APNs registration requested")
    }

    /// The APNs token: every enabled account declares it (and withdraws
    /// the one before).
    func registerPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        guard push.setAPNsToken(tokenHex) else { return }
        logger.log("[push]", .trace, "APNs token changed", ["token": tokenHex])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.regular)
        #endif
        await syncPushRegistrations()
    }

    /// The PushKit token (iOS only; the Mac registers none).
    func registerVoIPPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        guard push.setVoIPToken(tokenHex) else { return }
        logger.log("[push]", .trace, "VoIP token changed", ["token": tokenHex])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        await syncPushRegistrations()
    }

    /// PushKit took the token back: its target goes from every account.
    func invalidateVoIPPushToken() async {
        guard push.setVoIPToken(nil) else { return }
        logger.log("[push]", .warn, "VoIP token invalidated")
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        await syncPushRegistrations()
    }

    func handleIncomingVoIPPush(_ encryptedEnvelope: String?) async {
        logger.log("[push]", .trace, "VoIP encrypted envelope received", ["envelope": encryptedEnvelope ?? "<nil>"])
        guard let calls else {
            logger.log("[push]", .error, "VoIP push failed: calls unavailable")
            await reportFailedIncomingVoIPPush()
            return
        }

        guard let encryptedEnvelope else {
            #if DEBUG
                AppPushDiagnosticsStore.recordVoIPDecrypt("missing envelope")
            #endif
            logger.log("[push]", .error, "VoIP push missing encrypted envelope")
            await reportFailedIncomingVoIPPush()
            await prepareForIncomingVoIPPush()
            return
        }

        do {
            let payload = try AppPushEncryption.decryptPayload(encryptedEnvelope)
            guard case .call(let callPush) = payload else {
                #if DEBUG
                    AppPushDiagnosticsStore.recordVoIPDecrypt("wrong payload kind=\(payload)")
                #endif
                logger.log("[push]", .error, "summary payload received on VoIP push channel")
                await reportFailedIncomingVoIPPush()
                await prepareForIncomingVoIPPush()
                return
            }

            let media = callPush.media.map(\.rawValue).sorted().joined(separator: ",")
            #if DEBUG
                AppPushDiagnosticsStore.recordVoIPDecrypt("success kind=call id=\(callPush.sessionID) media=\(media)")
            #endif
            let reported = await calls.reportIncomingVoIPPush(callPush)
            #if DEBUG
                AppPushDiagnosticsStore.recordVoIPCallKit("\(reported ? "reported" : "rejected") id=\(callPush.sessionID)")
            #endif
            logger.log(
                "[push]",
                .trace,
                "VoIP push reported to CallKit",
                ["id": callPush.sessionID, "media": media, "reported": String(reported), "sender": callPush.sender]
            )
            if !reported {
                await reportFailedIncomingVoIPPush(name: callPush.name ?? callPush.sender, video: callPush.media.contains(.video))
            }
        } catch {
            #if DEBUG
                AppPushDiagnosticsStore.recordVoIPDecrypt("failed error=\(error)")
            #endif
            logger.log("[push]", .error, "VoIP push payload decryption or parsing failed", ["error": String(describing: error)])
            await reportFailedIncomingVoIPPush()
        }

        await prepareForIncomingVoIPPush()
    }

    private func reportFailedIncomingVoIPPush(name: String = "another.im", video: Bool = false) async {
        let callID = UUID()
        do {
            try await callKit.reportIncoming(callID: callID, name: name, video: video)
            callKit.reportEnded(callID: callID, reason: .failed)
        } catch {
            logger.log("[push]", .error, "failed VoIP push CallKit report failed", ["call": callID.uuidString, "error": error.localizedDescription])
        }
    }

    /// A VoIP push: the call rings on what the push said (the push key
    /// alone), and the backend comes up. The store is not opened for a
    /// ring: a locked one stays locked until the person answers
    /// (`unlockToAnswer`), so a call declined or missed never opens it. One
    /// open already (the person is in the app) connects as before.
    private func prepareForIncomingVoIPPush() async {
        logger.log("[push]", .trace, "VoIP push: preparing")
        await bootstrap()
        guard let runtime, (try? await runtime.api.storageStatus()) == .unlocked else { return }
        await runtime.resumeAccounts()
        await runtime.networkChanged()
    }

    /// The person answered a call the push rang while the store was locked:
    /// open it with the device key and bring the accounts up, so the call's
    /// propose arrives and is accepted. The UI stays behind the PIN, and the
    /// store locks again when the call is over (`relockAfterBackgroundWake`).
    /// False when it could not be opened.
    func unlockToAnswer() async -> Bool {
        logger.log("[push]", .trace, "answer on a locked store: opening it")
        await bootstrap()
        guard let runtime else {
            logger.log("[push]", .error, "answer: runtime unavailable")
            return false
        }
        do {
            try await unlockInBackground()
        } catch {
            logger.log("[push]", .error, "answer: unlock failed", ["error": error.localizedDescription])
            return false
        }
        await runtime.resumeAccounts()
        await runtime.networkChanged()
        return true
    }

    private func syncPushRegistrations() async {
        guard runtime != nil, storageStatus?.isOpen == true else {
            logger.log("[push]", .trace, "push sync skipped: store not open")
            return
        }
        for account in accounts where account.enabled {
            await syncPushRegistration(for: account.bareJID)
        }
    }

    /// Declare the account's targets with its own apushd (AppPushRegistrar:
    /// found with `search services`, else `push.<domain>`), withdrawing any
    /// it had before that are not wanted now. tacky's push module persists
    /// them and re-sends them together on every fresh session, so the
    /// server correlates them (push.tcl, D7: the app's own X25519 key rides
    /// along and the extension keeps decrypting).
    private func syncPushRegistration(for account: BareJID, force: Bool = false) async {
        guard let runtime, push.hasTokens else { return }
        await push.sync(account, api: runtime.api, force: force)
    }

    private func disablePushRegistration(for account: BareJID) async {
        guard let runtime else { return }
        await push.remove(account, api: runtime.api)
    }

    /// An account came online: its targets are declared if this run has
    /// not yet (tacky re-sends them itself on every later session).
    private func pushAccountReady(_ account: BareJID) async {
        guard accounts.contains(where: { $0.bareJID == account && $0.enabled }) else { return }
        await syncPushRegistration(for: account)
    }

    /// The account's server listed its services: the targets move when its
    /// push service is not the one they went to.
    private func pushServicesFound(_ account: BareJID, services: [TackyService]) async {
        guard let runtime, push.hasTokens,
              accounts.contains(where: { $0.bareJID == account && $0.enabled })
        else { return }
        await push.servicesFound(account, services: services, api: runtime.api)
    }

    // MARK: Background wakes

    /// A background push (`content-available`): mod_apush's wake, which
    /// apushd sends as a silent push so a session the server holds for this
    /// device is picked up again. With the store open (the app suspended,
    /// not locked), the accounts connect, get the time to catch up, and are
    /// suspended again if the app is still in the background. A locked store
    /// stays locked: as for a ring (H2), only the person opens it.
    func handleBackgroundPush(_ userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        let envelope = userInfo["apushEncrypted"] as? String
        let kind = envelope.flatMap { try? AppPushEncryption.decryptPayload($0) }
        logger.log("[push]", .trace, "background push", ["kind": kind.map { String(describing: $0) } ?? "<sealed or none>"])
        #if DEBUG
            AppPushDiagnosticsStore.recordWake(kind.map { "received kind=\(Self.payloadKind($0))" } ?? "received")
        #endif
        await bootstrap()
        guard let runtime, (try? await runtime.api.storageStatus()) == .unlocked else {
            logger.log("[push]", .trace, "wake: store locked, nothing to catch up")
            return .noData
        }
        let enabled = accounts.filter(\.enabled).map(\.bareJID)
        guard !enabled.isEmpty else { return .noData }
        await runtime.resumeAccounts()
        await runtime.networkChanged()
        await withTaskGroup(of: Void.self) { group in
            for account in enabled {
                group.addTask {
                    try? await runtime.waitForConnection(account, timeout: .seconds(15))
                }
            }
        }
        // The session is up; the server flushes what it held and the
        // archive catches up.
        try? await Task.sleep(for: .seconds(3))
        if !isForeground {
            let activeAccount = calls?.activeAccount
            if calls?.hasLiveCall != true || activeAccount != nil {
                await runtime.suspendAccounts(excluding: activeAccount)
            }
        }
        return .newData
    }

    private static func payloadKind(_ payload: AppPushPayload) -> String {
        switch payload {
        case .summary: "message"
        case .call: "call"
        case .wake: "wake"
        }
    }

    // MARK: Notices

    /// A notice was tapped or one of its actions chosen. A message's opens
    /// its chat; a call's (the Mac) answers, declines or just opens the app,
    /// where the call rings.
    func handleNoticeResponse(actionIdentifier: String, content: UNNotificationContent) async {
        if let call = AppPushNotice.call(fromUserInfo: content.userInfo),
           let response = AppPushNotice.callResponse(actionIdentifier: actionIdentifier) {
            await respondToCallNotice(call, response: response)
            return
        }
        guard actionIdentifier == UNNotificationDefaultActionIdentifier,
              let thread = AppPushNotice.chat(fromThread: content.threadIdentifier),
              let account = try? BareJID(thread.account),
              let chat = try? BareJID(thread.chat)
        else { return }
        notificationRoute.request(account: account, chat: chat)
    }

    private func respondToCallNotice(_ call: AppCallPush, response: AppPushNotice.CallResponse) async {
        logger.log("[push]", .trace, "call notice response", ["id": call.sessionID, "response": String(describing: response)])
        switch response {
        case .open:
            await bootstrap()
            if let account = try? BareJID(call.account), let chat = try? BareJID(AppPushNotice.bareJID(call.sender)) {
                notificationRoute.request(account: account, chat: chat)
            }

        case .answer(let video):
            await bootstrap()
            guard let calls, await calls.respondToCallNotice(call, answer: true, video: video) else {
                AppPushNotice.withdrawCall(sessionID: call.sessionID)
                return
            }

        case .decline:
            AppPushNotice.withdrawCall(sessionID: call.sessionID)
            await bootstrap()
            // Rejected once its propose arrives, which needs the session; a
            // locked store stays locked and the call rings out at the caller.
            guard let calls, let runtime, (try? await runtime.api.storageStatus()) == .unlocked else { return }
            guard await calls.respondToCallNotice(call, answer: false, video: false) else { return }
            await runtime.resumeAccounts()
            await runtime.networkChanged()
        }
    }

    #if DEBUG
        func pushDiagnosticsSnapshot() async -> AppPushDiagnosticsSnapshot {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let stored = AppPushDiagnosticsStore.snapshot()
            let platform = push.platform
            let services = accounts.filter(\.enabled).map { account in
                "\(account.bareJID.rawValue) → \(push.serviceJID(for: account.bareJID) ?? "not registered")"
            }
            return AppPushDiagnosticsSnapshot(
                apsEnvironment: "development",
                path: platform.pathDescription,
                authorization: Self.authorizationLabel(settings.authorizationStatus),
                alerts: Self.notificationSettingLabel(settings.alertSetting),
                sounds: Self.notificationSettingLabel(settings.soundSetting),
                regularToken: Self.shortPushToken(push.apnsToken),
                voIPToken: platform.usesVoIPPush ? Self.shortPushToken(push.voIPToken) : "none (no PushKit on the Mac)",
                serviceJID: services.isEmpty ? "no enabled account" : services.joined(separator: "\n"),
                pushModule: AppPushConfiguration.pushModule,
                voipPushModule: platform.usesVoIPPush ? AppPushConfiguration.voipPushModule : "none",
                regularCallPush: platform == .macCatalyst ? "also (messages + calls)" : "<none> (messages only)",
                voIPCallPush: platform.usesVoIPPush ? "only (calls only)" : "none",
                publicKeyFingerprint: (try? AppPushEncryption.publicKeyFingerprint()) ?? "unavailable",
                regularRegistration: stored.regularRegistration,
                voIPRegistration: stored.voIPRegistration,
                regularPush: stored.regularPush,
                regularDecrypt: stored.regularDecrypt,
                voIPPush: stored.voIPPush,
                voIPDecrypt: stored.voIPDecrypt,
                voIPCallKit: stored.voIPCallKit,
                voIPJMI: stored.voIPJMI,
                wake: stored.wake
            )
        }

        private static func shortPushToken(_ value: String?) -> String {
            guard let value else { return "unavailable" }
            guard value.count > 24 else { return value }
            return "\(value.prefix(12))…\(value.suffix(8))"
        }

        private static func authorizationLabel(_ status: UNAuthorizationStatus) -> String {
            switch status {
            case .notDetermined: "not determined"
            case .denied: "denied"
            case .authorized: "authorized"
            case .provisional: "provisional"
            case .ephemeral: "ephemeral"
            @unknown default: "unknown"
            }
        }

        private static func notificationSettingLabel(_ setting: UNNotificationSetting) -> String {
            switch setting {
            case .notSupported: "not supported"
            case .disabled: "disabled"
            case .enabled: "enabled"
            @unknown default: "unknown"
            }
        }
    #endif
}

#if DEBUG
    struct AppPushDiagnosticsSnapshot {
        let apsEnvironment: String
        /// iOS (APNs + PushKit) or the Mac (APNs alone, calls as notices).
        let path: String
        let authorization: String
        let alerts: String
        let sounds: String
        let regularToken: String
        let voIPToken: String
        let serviceJID: String
        let pushModule: String
        let voipPushModule: String
        let regularCallPush: String
        let voIPCallPush: String
        let publicKeyFingerprint: String
        let regularRegistration: String
        let voIPRegistration: String
        let regularPush: String
        let regularDecrypt: String
        let voIPPush: String
        let voIPDecrypt: String
        let voIPCallKit: String
        let voIPJMI: String
        let wake: String
    }
#endif

// MARK: - Runtime events
extension AppEnvironment {
    private func startRuntimeEventConsumer(runtime: XMPPRuntime) {
        guard runtimeEventTask == nil else { return }
        runtimeEventTask = Task { @MainActor [weak self] in
            let events = await runtime.events()
            for await event in events {
                guard let self else { return }
                await handleRuntimeEvent(event)
            }
        }
    }

    private func handleRuntimeEvent(_ event: XMPPEvent) async {
        switch event.kind {
        case .storageLocked:
            if !personUnlocking {
                pinGatePassed = false
            }
            avatars.removeAll()
            await refreshAppState()
            clientScopeRevision &+= 1

        case .storageUnlocked:
            // A background wake's unlock (the device key alone) leaves the
            // lock screen where it is: only the person passing it opens the
            // app (review 2026-09-29, H2).
            if rootState == .locked, pinGatePassed {
                await onUnlocked()
            }

        case .storageDestroyed:
            // Fresh and plaintext now: the PIN setup (resetStore, or a
            // destroy from elsewhere).
            pinGatePassed = false
            await refreshAppState()

        case .accountAdded, .accountRemoved, .accountEnabled, .accountDisabled:
            _ = try? await reloadAccounts()
            accountsRevision &+= 1

        case .connectionState(.ready):
            if let account = event.account {
                await pushAccountReady(account)
            }

        case .searchServices(let services):
            if let account = event.account {
                await pushServicesFound(account, services: services)
            }

        case .chatListItem(let entry):
            if let account = event.account {
                noteMute(account: account, entry: entry)
            }

        case .notifySettings(let jid, let muted, _, let until):
            if let account = event.account {
                var mirror = muteMirror
                mirror.set(account: account.rawValue, jid: ChatEntry.stripJoin(jid), until: muted ? until : nil)
                saveMuteMirror(mirror)
            }

        case .certificateUntrusted(let certificate):
            noteUntrustedCertificate(certificate)

        case .backendDead(let reason):
            rootState = .failed(reason.isEmpty ? "The backend stopped." : reason)

        default:
            break
        }
    }

    /// NOTIFY.md §2: the extension cannot ask the backend, so the app keeps
    /// the mute list in the app-group container, from every chat row it sees.
    private func noteMute(account: BareJID, entry: ChatEntry) {
        var mirror = muteMirror
        mirror.set(account: account.rawValue, jid: entry.bareJID, until: entry.isMuted() ? entry.mutedUntil : nil)
        saveMuteMirror(mirror)
    }

    /// Feed the mirror from a whole chat list (the list screen calls this after `chatlist get`).
    func noteMutes(account: BareJID, entries: [ChatEntry]) {
        var mirror = muteMirror
        mirror.accounts[account.rawValue.lowercased()] = nil
        for entry in entries where entry.isMuted() {
            mirror.set(account: account.rawValue, jid: entry.bareJID, until: entry.mutedUntil)
        }
        mirror.setRooms(account: account.rawValue, entries.filter(\.isRoom).map(\.bareJID))
        saveMuteMirror(mirror)
    }

    private func saveMuteMirror(_ mirror: AppMuteMirror) {
        guard mirror != muteMirror else { return }
        muteMirror = mirror
        do {
            try mirror.save()
        } catch {
            logger.log("[notify]", .error, "mute mirror save failed", ["error": error.localizedDescription])
        }
    }

    /// Whether a chat is muted, as the app last saw it.
    func isMuted(account: BareJID, jid: String) -> Bool {
        muteMirror.isMuted(account: account.rawValue, jid: ChatEntry.stripJoin(jid))
    }
}

// MARK: - Certificates that do not verify (CERTPIN)
extension AppEnvironment {
    /// Queue a refused certificate for the root screen's sheet. The same
    /// server asked about again (the connection and a transfer at once)
    /// replaces its question rather than adding one.
    func noteUntrustedCertificate(_ certificate: UntrustedCertificate) {
        let same = { (other: UntrustedCertificate) in
            other.scope == certificate.scope && other.account == certificate.account && other.host == certificate.host
        }
        certificateQueue.removeAll(where: same)
        if let current = pendingCertificate, same(current) {
            pendingCertificate = certificate
            return
        }
        if pendingCertificate == nil {
            pendingCertificate = certificate
        } else {
            certificateQueue.append(certificate)
        }
    }

    /// Close the question with nothing stored; the next one, if any, follows.
    func dismissPendingCertificate() {
        pendingCertificate = certificateQueue.isEmpty ? nil : certificateQueue.removeFirst()
    }

    /// The backend took the answer to `answered`: that question closes, and
    /// only that one. The answer reconnects, and a report that came in the
    /// meantime for the same host (a changed certificate, the loud case) has
    /// replaced it as the pending one: it stays to be asked.
    func finishAnsweredCertificate(_ answered: UntrustedCertificate) {
        if pendingCertificate == answered {
            dismissPendingCertificate()
        }
    }

    /// "Trust this certificate": pin exactly the pending one for its host.
    func trustPendingCertificate() async throws {
        guard let certificate = pendingCertificate else { return }
        if certificate.scope == .app {
            try await api().settingTrustCertificate(host: certificate.host, sha256: certificate.sha256)
        } else {
            // A sign-up's is answered for its domain the same way.
            try await api().accountTrustCertificate(certificate.account, host: certificate.host, sha256: certificate.sha256)
        }
        finishAnsweredCertificate(certificate)
    }

    /// "Ignore for 7 days": any failing certificate on the pending host, for a week.
    func ignorePendingCertificate() async throws {
        guard let certificate = pendingCertificate else { return }
        if certificate.scope == .app {
            _ = try await api().settingIgnoreCertificateErrors(host: certificate.host)
        } else {
            _ = try await api().accountIgnoreCertificateErrors(certificate.account, host: certificate.host)
        }
        finishAnsweredCertificate(certificate)
    }
}

// MARK: - Lifecycle
extension AppEnvironment {
    func handleScenePhase(_ phase: ScenePhase) async {
        switch phase {
        case .active:
            isForeground = true
            calls?.setForeground(true)
            await autolockIfAway()
            await bootstrap()
            await relockAfterBackgroundWake()
            if let runtime, isStoreOpen {
                await runtime.resumeAccounts()
                await runtime.setApplicationActive(true)
            }

        case .background:
            isForeground = false
            calls?.setForeground(false)
            if pinGatePassed { backgroundedAt = .now }
            await relockAfterBackgroundWake()
            if let runtime, isStoreOpen {
                await runtime.setApplicationActive(false)
                let activeAccount = calls?.activeAccount
                if calls?.hasLiveCall != true || activeAccount != nil {
                    await runtime.suspendAccounts(excluding: activeAccount)
                }
            }

        case .inactive:
            break

        @unknown default:
            break
        }
    }

    // ponytail: background time only, not idle time in the foreground; add an
    // idle timer if the foreground case is asked for. The delay is trusted
    // even when `storage info` says it is not vouched for (autolockVerified).
    /// The app lock's timer, the app's own since libtacky alpha8 runs none:
    /// back from the background after at least the stored delay, the app is
    /// locked as by *Lock now* -- unless a call is live, which locking would
    /// drop. A suspended app runs no timer, so the check is made on return; an
    /// app killed in the background starts locked anyway.
    private func autolockIfAway() async {
        guard let since = backgroundedAt else { return }
        backgroundedAt = nil
        guard pinGatePassed, calls?.hasLiveCall != true, let runtime,
              let seconds = try? await runtime.api.storageLockInfo().autolockSeconds,
              seconds > 0, ContinuousClock.now - since >= .seconds(seconds)
        else { return }
        await lock()
    }

    private func handleNetworkPathChange(_ change: NetworkPathChange) async {
        guard isForeground || calls?.hasLiveCall == true, isStoreOpen, let runtime else { return }
        logger.log("[network]", .trace, "path changed", ["from": change.previous.description, "to": change.current.description])
        await runtime.networkChanged()
    }
}

// MARK: - Logs
extension AppEnvironment {
    func logChatError(operation: String, owner: BareJID, dialog: BareJID, error: any Error) {
        var metadata = [
            "dialog": dialog.rawValue,
            "operation": operation,
            "owner": owner.rawValue
        ]
        if let error = error as? XMPPError {
            metadata["kind"] = String(describing: error.kind)
        }
        metadata["error"] = error.localizedDescription
        logger.log("[chat]", .error, "operation failed", metadata, nil)
    }

    private static func makeLogger() -> AppLogger {
        AppLogger()
    }

    func exportLogURL() async throws -> URL? {
        try await logger.exportLogURL()
    }

    func clearLogs() async throws {
        try await logger.clearLogs()
    }
    // swiftlint:disable:next file_length
}
