import CallKit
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
///
/// Since libtacky 1.0.4 the store is split in two tiers (`storage split`):
/// the call tier, accounts.db, under the keyring `AppDeviceKey` (K1) opens
/// without the person, so a call answered on the lock screen can sign the
/// accounts in (`storage status` = `call`); and the main tier, every
/// account's history, roster and keys, under a keyring only the PIN with
/// `AppPresenceKey` (K2, released by the Secure Enclave inside Face ID,
/// Touch ID or the passcode) or K2 alone opens. A store made before the
/// split is moved on the person's first unlock after the update.
@MainActor
final class AppEnvironment: ObservableObject {
    @Published private(set) var rootState: RootState
    @Published private(set) var accountsRevision: UInt64 = 0
    @Published private(set) var clientScopeRevision: UInt64 = 0
    @Published private(set) var privacySettings: AppPrivacySettings
    /// bumped once for each burst of privacy choices another device changed, for the toast
    @Published private(set) var privacySyncedNotices: UInt64 = 0
    /// the accounts the last burst changed, in the order they came
    private(set) var privacySyncedAccounts: [BareJID] = []
    @Published private(set) var interfaceSettings: AppInterfaceSettings
    @Published private(set) var attachmentSettings: AppAttachmentSettings
    @Published private(set) var avatars: AvatarService
    /// The backend's storage state, once read.
    private(set) var storageStatus: StorageStatus?
    /// What the lock screen may offer, read while locked.
    @Published private(set) var lockInfo: StorageLockInfo?
    /// Every configured account, as last read from the backend.
    @Published private(set) var accounts: [AccountRecord] = []
    /// The refused certificate the root screen asks about now (CERTPIN,
    /// Features/Certificates); the rest wait in `certificateQueue`.
    @Published private(set) var pendingCertificate: UntrustedCertificate?
    var certificateQueue: [UntrustedCertificate] = []
    /// The OMEMO key question the root screen asks now (a new device, a
    /// changed key: Features/OMEMOPrompts); the rest wait in `omemoPromptQueue`.
    @Published var pendingOMEMOPrompt: OMEMOPrompt?
    /// The account just signed in whose folders are asked about now (Features/FolderSync).
    @Published var folderSyncQuestion: BareJID?
    /// Encrypted history between the account's devices: the switch and the line (HistorySync.swift).
    private(set) lazy var historySync = HistorySync(api: { [weak self] in try? self?.api() })
    /// the apps in chats (Features/Webxdc)
    private(set) lazy var webxdc = WebxdcHost(api: { [weak self] in
        guard let self else { throw XMPPError.notRunning }
        return try api()
    }, logger: logger)
    /// The account's own devices verified by comparing: the session on screen, the reminder (OwnVerify.swift).
    private(set) lazy var ownVerify = OwnVerify(api: { [weak self] in try? self?.api() })
    var omemoPromptQueue: [OMEMOPrompt] = []
    var omemoLater = OMEMOLater(defaults: .standard)
    /// times every question was dropped: one still being checked then is not shown
    var omemoPromptDrops = 0
    /// The `xmpp:` links handed to the app, waiting for a screen that can
    /// act on them (Features/Links).
    let links = XMPPLinkInbox()
    /// the chat of a tapped notice, waiting for the tabs (Features/Notices)
    let noticeTaps = NoticeTapInbox()

    let logger: AppLogger
    private var bootstrapTask: Task<Void, Never>?
    private var runtimeEventTask: Task<Void, Never>?
    private var regularPushTokenHex: String?
    private var voIPPushTokenHex: String?
    /// push for accounts on servers that are not ours (PublicPush.swift)
    private lazy var publicPush: PublicPush = {
        let push = PublicPush { [logger] tags in
            do {
                try tags.save()
            } catch {
                logger.log("[push]", .error, "push tags save failed", error: error)
            }
        }
        push.retry = { [weak self] account in
            guard let self, let jid = try? BareJID(account), accounts.contains(where: { $0.enabled && $0.bareJID == jid }) else { return }
            Task { await self.syncPushRegistration(for: jid) }
        }
        return push
    }()
    /// the accounts whose messages or calls may not arrive while the app is closed, of those that are on (`pushAccounts`)
    private(set) lazy var pushTroubles = PushTroubles(
        read: { [weak self] in try await self?.pushStanding(of: $0) },
        askAgain: { [weak self] account in
            self?.publicPush.askAgain(account.rawValue)
            await self?.syncPushRegistration(for: account)
        }
    )

    var pushAccounts: [BareJID] {
        accounts.filter(\.enabled).map(\.bareJID)
    }

    private let runtime: XMPPRuntime?
    private let callKit: CallKitController
    private(set) var calls: CallsModel?
    /// The rooms destroyed or found gone this session, whose chats offer no Join.
    let destroyedRooms = DestroyedRooms()
    /// The files queued over each chat's composer, for the session, each
    /// uploaded as it is added (ComposerTray.swift).
    /// Rooms with channels (libtacky's `mux`, Muc2Store.swift) and their voice channels (Muc2VoiceStore.swift).
    private(set) lazy var muc2 = Muc2Store(runtime: runtime)
    private(set) lazy var muc2Voice = Muc2VoiceStore(runtime: runtime)
    /// A store found plaintext at start, and the accounts' stores at their one-time work after an upgrade.
    let storageNotices = StorageNotices()
    /// Which chats are on screen, so that none alerts for them.
    let chatLooking = ChatLooking()
    /// The live session's notices (LocalNotices).
    let localNotices = LocalNotices()
    private(set) lazy var composerTrays = ComposerTrays { [weak self] in try? self?.attachmentService() }
    /// where each chat was left away from its newest row, for the session, by account and chat (ChatViewModel)
    var chatPlaces: [String: ChatPlace] = [:]
    /// Each account's block list, lowercased, as `blocking Changed` last
    /// said it (libtacky sends it on every connect) or a read noted it: a
    /// chat opened takes its standing from here, not `blocking list` whole.
    private(set) var blockedJIDs: [BareJID: Set<String>] = [:]
    /// the accounts whose server blocks (XEP-0191): `blocking Changed` comes from no other
    private var blockingAccounts: Set<BareJID> = []
    /// The chat list's row for an account's chat, as the list holds it
    /// (`MainScreen` hands it the list's): a chat opened from the contacts,
    /// a search or a link takes its row here, not from `chatlist get` whole.
    var heldChatRow: (@MainActor (BareJID, String) -> ChatEntry?)?
    /// the same list's secret chats with a conversation to end
    var heldLiveSecrets: (@MainActor () -> [(owner: BareJID, chat: String)])?
    /// the secret chats the last going away ended (`SecretChat.key`), for them to say so
    private(set) var secretsLeft: Set<String> = []
    private let runtimeCreationError: Error?
    private let attachmentCreationError: Error?
    private let attachments: AttachmentService?
    private var networkChangeMonitor: NetworkChangeMonitor?
    private var isForeground = false
    /// what the scene last said it is, `.active` being ChatLooking's app in front; nil before it said anything
    private var scenePhase: ScenePhase?
    private var muteMirror = AppMuteMirror.load()
    private var lastPromptWork: Task<Void, Never>?
    private var unreadDue: AppUnreadMirror?
    private var unreadSave: Task<Void, Never>?
    /// each account's newest privacy read or write: an older read's answer is dropped
    private var privacyAsks: [BareJID: UInt64] = [:]
    /// failed privacy reads in a row, and the next try, by account
    private var privacyFailures: [BareJID: Int] = [:]
    private var privacyRetries: [BareJID: Task<Void, Never>] = [:]
    /// accounts that took the account's values back ("Synced on this iPhone" on), until that read answers
    private var privacyRejoining: Set<BareJID> = []
    private var privacyNotice: Task<Void, Never>?
    private var privacyNoticeAccounts: [BareJID] = []
    /// K2, the key that needs the person (`AppPresenceKey`; a test's fake).
    let presence: PresenceKeys
    /// Whether the person has passed the PIN (or Face ID) since the store
    /// was last locked. Kept apart from the store's own state (review
    /// 2026-09-29, H2): a VoIP wake opens the store with the device key
    /// alone, so the calls can ring, and that must not open the app -- the
    /// UI stays behind the lock screen until someone passes it.
    private(set) var pinGatePassed = false
    /// While the person's own unlock runs: the `storage <Locked>` its relock
    /// causes (`relockForThePerson`) must not undo what it is about to pass.
    private(set) var personUnlocking = false
    /// While a backup is being restored (`restoreBackup`): the store it
    /// destroys on the way is not a start over, so the setup screen does
    /// not come for the `storage <Destroyed>` that says so.
    private var restoringBackup = false
    /// When the person last left an open app for the background: the app's
    /// auto-lock counts from here (`autolockIfAway`). A continuous clock, so
    /// neither a sleep nor a change of the wall clock shortens the delay.
    private var backgroundedAt: ContinuousClock.Instant?
    /// The auto-lock's delay in seconds as the backend last said it or was
    /// told it (`autolockIfAway`), nil until then. Only this app writes it.
    private var autolockDelay: Int?
    /// The backend asked about the delay beside a return the app judged by
    /// itself (`confirmAutolock`).
    private var autolockAsk: Task<Void, Never>?
    /// Counts the returns: a close of the messages asked for while away is
    /// dropped when its answer comes after one (`closeMainWhileAway`).
    private var returns = 0
    /// K2 for opening the messages again without a prompt while the app
    /// lives (`closeMainWhileAway`, `reopenAfterAway`).
    let mainKeyHold = AppMainKeyHold()
    /// The messages' tier was closed because the phone locked or the app
    /// stayed away, not by the person: the lock screen is not shown for it,
    /// and coming back opens it again with `mainKeyHold`.
    private var closedWhileAway = false
    /// The close that follows a stay in the background, and the time iOS
    /// gives the app to make it.
    private var awayCloseTask: Task<Void, Never>?
    private var awayBackgroundTask: UIBackgroundTaskIdentifier = .invalid
    /// the accounts suspended again once a call that came while the app was away is over (`suspendAfterCall`)
    private var afterCallSuspend: Task<Void, Never>?
    /// the background wakes for pushes that name no chat, running now
    private var pushWakes = 0
    /// the lock after a background wake, while it is at work (`relockAfterBackgroundWake`)
    private var relock: Task<Void, Never>?
    /// the store was opened while a call was on: the account of the call gets its chats only at the call's end (`readAfterCall`)
    private var openedDuringCall = false
    /// the lock (`lock`) while the backend is at it: the person's unlock waits for its end
    private var locking: Task<Void, Never>?
    /// how long after the way out the messages close (`awayCloseDelay`); shorter in the tests
    var awayCloseWait: Duration = AppEnvironment.awayCloseDelay
    /// the time the call's last stanzas are given to go out before the sockets drop; none in the tests
    var afterCallSuspendGrace: Duration = .seconds(2)
    /// The Mac's sleep, wake and screen lock (`MacPowerEvents`) and its
    /// scene phases, handled one after another in the order they came
    /// (`enqueueMacLifecycle`), and where they stand: a lock and a sleep
    /// usually come together, and a wake before the unlock brings the
    /// connection back but not the messages.
    private var macPowerEvents: MacPowerEvents?
    private var macLifecycleQueue: Task<Void, Never>?
    private var macPower = MacPowerState()
    private(set) lazy var menuBar = MacMenuBar { [weak self] status in
        Task { await self?.setMenuBarStatus(status) }
    }

    private init(
        rootState: RootState,
        runtime: XMPPRuntime?,
        runtimeCreationError: Error?,
        logger: AppLogger,
        presence: PresenceKeys = .system
    ) {
        self.rootState = rootState
        self.logger = logger
        self.runtime = runtime
        self.presence = presence
        let callKit = CallKitController()
        self.callKit = callKit
        avatars = AvatarService(runtime: runtime, logger: logger)
        privacySettings = AppPrivacySettings()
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
        calls?.onCallOver = { [weak self] in
            // the call was all that let a woken app run: iOS freezes it a moment after the call's end, the lock half
            // done and the accounts' sockets left open for a server that then pushes nothing until they time out
            await self?.whileLetRun("call-over") {
                await self?.relockAfterBackgroundWake()
                await self?.closeLeftOpen()
            }
            self?.suspendAfterCall()
            // beside the call's end, which waits for this
            Task { await self?.readAfterCall() }
        }
        calls?.onPersonActed = { [weak self] in
            Task { await self?.personActedOnCall() }
        }
        calls?.onMissedCall = { [weak self] ring in
            // as the call's end: the ring was all that let a woken app run
            await self?.whileLetRun("missed-call") {
                await self?.localNotices.missedCall(account: ring.account, jid: ring.peer, sid: ring.sid, video: ring.video, name: ring.name)
            }
        }
        // The phone locking (heard while the app runs, in front or in its
        // last seconds in the background) closes the messages at once.
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.attachments?.setDeviceLocked(true)
                await self?.closeMainWhileAway()
            }
        }
        // the cache of downloaded files is closed while the phone is locked
        NotificationCenter.default.addObserver(
            forName: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in await self?.attachments?.setDeviceLocked(false) }
        }
        // an unlock the suspended app did not hear is read on its way back to the front
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            let locked = !UIApplication.shared.isProtectedDataAvailable
            Task { @MainActor [weak self] in await self?.attachments?.setDeviceLocked(locked) }
        }
        if !UIApplication.shared.isProtectedDataAvailable {
            Task { [attachments] in await attachments?.setDeviceLocked(true) }
        }
        // The Mac's sleep, wake and screen lock, which its scene phase does
        // not show (`handleMacPowerEvent`).
        #if targetEnvironment(macCatalyst)
        // Called on the main thread, in the system's order; a Task each
        // would not keep that order.
        macPowerEvents = MacPowerEvents { [weak self] event in
            MainActor.assumeIsolated {
                _ = self?.enqueueMacLifecycle { [weak self] in await self?.handleMacPowerEvent(event) }
            }
        }
        #endif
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
                AppPresenceKey.reset()
                logger.log("[bootstrap]", .info, "storage generation changed: the old app's files were removed")
            }
            if !logger.store.isOn {
                // the files of a development build from before the switch
                Task.detached(priority: .utility) { try? await logger.store.setOn(false) }
            }
            let runtime = try XMPPRuntime.library(logger: logger, clientForm: TackyConfiguration.clientForm)
            let env = AppEnvironment(
                rootState: .loading,
                runtime: runtime,
                runtimeCreationError: nil,
                logger: logger
            )
            // what was told of is kept beside the extension's own note of its pushes; a test keeps it in memory
            env.localNotices.keeper = .files
            return env
        } catch {
            return AppEnvironment(
                rootState: .failed(error.localizedDescription),
                runtime: nil,
                runtimeCreationError: error,
                logger: logger
            )
        }
    }

    /// For XCTest: an environment over a `FakeTransport`, and K2 from
    /// `presence` (the simulator under XCTest cannot put up the sheet).
    static func makeForTesting(transport: any TackyTransport, presence: PresenceKeys = .system, rootState: RootState = .loading) -> AppEnvironment {
        let logger = AppEnvironment.makeLogger()
        let env = AppEnvironment(
            rootState: rootState,
            runtime: XMPPRuntime(logger: logger, transport: transport),
            runtimeCreationError: nil,
            logger: logger,
            presence: presence
        )
        env.omemoLater = OMEMOLater()
        return env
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
    /// One of the switches libtacky's setting table holds (`PrivacySwitch`),
    /// written as anotherim-js's Preferences writes it: the backend keeps
    /// it, so no copy goes to the defaults and nothing writes it again at
    /// the next start. Turning `preserve_history` off purges what was kept;
    /// the screen asks first. With no backend to take it nothing is written,
    /// and the switch goes back to what it was.
    func setPrivacySwitch(_ setting: PrivacySwitch, on: Bool) async {
        guard let runtime, await runtime.isBackendRunning else {
            objectWillChange.send()
            return
        }
        await runtime.api.settingSet(setting.key, value: setting.stored(on: on))
        privacySettings.set(setting, on: on)
        if setting == .profileStyles, on {
            await avatars.markAgain()
        }
    }

    /// `link_previews`, one of libtacky's three words; with no backend to take it nothing is written
    func setLinkPreviews(_ choice: TackyLinkPreviewSetting) async {
        guard let runtime, await runtime.isBackendRunning else {
            objectWillChange.send()
            return
        }
        await runtime.api.settingSet(TackyLinkPreviewSetting.settingKey, value: choice.rawValue)
        privacySettings.linkPreviews = choice
    }

    /// One account's privacy choice (`setting set -acc`), which libtacky
    /// carries to the account's verified devices. Shown at once, then read
    /// back, since a choice can move another (calls follow messages while
    /// unset). With no backend to take it nothing is written.
    func setPrivacyChoice(_ choice: PrivacyChoice, on: Bool, account: BareJID) async {
        guard let runtime, await runtime.isBackendRunning else {
            objectWillChange.send()
            return
        }
        privacyAsks[account, default: 0] &+= 1
        if !privacySettings.isLocal(account), !privacySettings.unsynced.contains(account), await runtime.state(for: account) != .ready {
            await runtime.api.settingSet(PrivacyChoice.unsyncedKey, value: "1", acc: account.rawValue)
        }
        await runtime.api.settingSet(choice.key, value: on ? "1" : "0", acc: account.rawValue)
        privacySettings.set(choice, on: on, account: account)
        calls?.setCallsFromStrangers(privacySettings.callsFromStrangers)
        await reloadPrivacyChoices(of: [account])
    }

    /// "Format text": the bubbles read the word from this device as they draw, so it is kept here as
    /// written to libtacky.
    func setMessageStyling(_ on: Bool) async {
        let value = on ? "1" : "0"
        MessageStyling.keep(value)
        await runtime?.api.settingSet(MessageStyling.settingKey, value: value)
    }

    /// libtacky's `message_styling` at each store open. Never written there yet, the word this device
    /// kept before it lived in libtacky goes there once.
    func readMessageStyling() async {
        guard let runtime, let value = try? await runtime.api.settingGet(MessageStyling.settingKey) else { return }
        if value.isEmpty, !MessageStyling.isOn() {
            await runtime.api.settingSet(MessageStyling.settingKey, value: "0")
            return
        }
        MessageStyling.keep(value)
    }

    /// Read those switches from the backend in one request: at each store
    /// open, and again when the privacy page shows, so a value another
    /// frontend or a restored backup wrote is what the page shows. An
    /// unanswered read keeps what was there.
    func reloadPrivacySwitches() async {
        guard isStoreOpen, let runtime,
              let values = try? await runtime.api.settingGetMany(PrivacySwitch.allCases.map(\.key) + [TackyLinkPreviewSetting.settingKey])
        else { return }
        var settings = privacySettings
        settings.read(values)
        if settings != privacySettings { privacySettings = settings }
    }

    /// `setting privacy_status` of each account, asked at once, with this
    /// device's OMEMO id where it is not known yet, and whether a choice
    /// written offline still waits: an account connected now has had it
    /// sent, and loses the mark. A failed read is asked
    /// again after 1 s, 2 s, 4 s ... at most a minute apart, as the web
    /// does. An account no longer listed is forgotten.
    func reloadPrivacyChoices(of accounts: [BareJID]) async {
        guard isStoreOpen, let runtime else { return }
        let api = runtime.api
        var asked: [BareJID: UInt64] = [:]
        for account in accounts {
            privacyAsks[account, default: 0] &+= 1
            asked[account] = privacyAsks[account]
            privacyRetries.removeValue(forKey: account)?.cancel()
        }
        let unknownDevices = Set(accounts.filter { privacySettings.ownDevices[$0] == nil })
        let answers = await withTaskGroup(of: PrivacyAnswer.self) { group in
            for account in accounts {
                group.addTask {
                    let status = try? await api.settingPrivacyStatus(account.rawValue)
                    let device = unknownDevices.contains(account) ? try? await api.omemoDeviceID(account.rawValue) : nil
                    var unsynced = (try? await api.settingGet(PrivacyChoice.unsyncedKey, acc: account.rawValue)) == "1"
                    if unsynced, await runtime.state(for: account) == .ready {
                        await api.settingSet(PrivacyChoice.unsyncedKey, value: "", acc: account.rawValue)
                        unsynced = false
                    }
                    return PrivacyAnswer(account: account, status: status, device: device, unsynced: unsynced)
                }
            }
            var read: [PrivacyAnswer] = []
            for await answer in group {
                read.append(answer)
            }
            return read
        }
        let listed = Set(self.accounts.map(\.bareJID))
        var settings = privacySettings
        settings.accounts = settings.accounts.filter { listed.contains($0.key) }
        settings.ownDevices = settings.ownDevices.filter { listed.contains($0.key) }
        settings.unsynced = settings.unsynced.intersection(listed)
        for account in Set(privacyAsks.keys).subtracting(listed) {
            forgetPrivacyReads(of: account)
        }
        for answer in answers where listed.contains(answer.account) {
            let account = answer.account
            if let device = answer.device, device != 0 {
                settings.ownDevices[account] = device
            }
            guard privacyAsks[account] == asked[account] else { continue }
            if answer.unsynced {
                settings.unsynced.insert(account)
            } else {
                settings.unsynced.remove(account)
            }
            if let status = answer.status {
                settings.accounts[account] = status
                privacyFailures[account] = nil
                privacyRejoining.remove(account)
            } else {
                retryPrivacyRead(of: account)
            }
        }
        if settings != privacySettings {
            privacySettings = settings
        }
        // the call tier has no roster for the backend to judge a stranger
        // by: CallsModel checks the propose itself
        calls?.setCallsFromStrangers(privacySettings.callsFromStrangers)
    }

    /// `privacy_local`, the account's own setting, shown inverted as "Synced on
    /// this iPhone": on, this device keeps its own values; off, it takes the
    /// account's, which is the person's own act, so no "changed on another
    /// device" is said for it.
    func setPrivacyLocal(_ on: Bool, account: BareJID) async {
        guard let runtime, await runtime.isBackendRunning else {
            objectWillChange.send()
            return
        }
        privacyAsks[account, default: 0] &+= 1
        if !on {
            privacyRejoining.insert(account)
        }
        await runtime.api.settingSet(PrivacyChoice.localKey, value: on ? "1" : "0", acc: account.rawValue)
        privacySettings.setLocal(on, account: account)
        await reloadPrivacyChoices(of: [account])
    }

    /// a change another device made, said once for a burst of them
    func notePrivacySynced(account: BareJID) {
        guard !privacyRejoining.contains(account) else { return }
        if !privacyNoticeAccounts.contains(account) {
            privacyNoticeAccounts.append(account)
        }
        guard privacyNotice == nil else { return }
        privacyNotice = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard let self, !Task.isCancelled else { return }
            privacyNotice = nil
            privacySyncedAccounts = privacyNoticeAccounts
            privacyNoticeAccounts = []
            privacySyncedNotices &+= 1
        }
    }

    /// a notice not yet shown when the store locks is never shown
    private func dropPrivacyNotice() {
        privacyNotice?.cancel()
        privacyNotice = nil
        privacyNoticeAccounts = []
    }

    private func retryPrivacyRead(of account: BareJID) {
        let failures = (privacyFailures[account] ?? 0) + 1
        privacyFailures[account] = failures
        let delay = min(1 << min(failures - 1, 6), 60)
        let asked = privacyAsks[account]
        privacyRetries[account] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled, privacyAsks[account] == asked,
                  accounts.contains(where: { $0.bareJID == account })
            else { return }
            // off the list first: the read cancels a waiting retry, this one included
            privacyRetries[account] = nil
            await reloadPrivacyChoices(of: [account])
        }
    }

    private func forgetPrivacyReads(of account: BareJID) {
        privacyAsks[account] = nil
        privacyFailures[account] = nil
        privacyRejoining.remove(account)
        privacyRetries.removeValue(forKey: account)?.cancel()
    }
}

// MARK: - Interface settings
extension AppEnvironment {
    func setChatAutofocusEnabled(_ enabled: Bool) {
        interfaceSettings.chatAutofocus = enabled
        interfaceSettings.save()
    }

    /// The text size, kept and drawn at once, every screen in place.
    func setTextSize(_ step: Double) {
        interfaceSettings.textSize = TextScale.clamped(step)
        interfaceSettings.save()
        TextScale.shared.setStep(step)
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

        Self.removeLeftoverRestoreCopies()

        let task = Task { @MainActor in
            // A backup staged when the app was last killed (BackupExportSheet).
            BackupExportModel.sweepStaged()
            menuBar.show(showsMenuBarIcon)
            do {
                guard let runtime else {
                    throw runtimeCreationError ?? XMPPError.notRunning
                }
                await attachments?.start()
                calls?.setCallsFromStrangers(privacySettings.callsFromStrangers)
                await calls?.start()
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
        let wasWhole = storageStatus == .unlocked
        let next: RootState
        do {
            next = try await resolveRootState(rereadingAccounts: !wasOpen)
        } catch {
            next = .failed(error.localizedDescription)
        }
        if rootState != next { rootState = next }
        // Again from `call` to `unlocked`: libtacky built the accounts'
        // full sessions beside the call's, and they want the same.
        if (!wasOpen && isStoreOpen) || (!wasWhole && storageStatus == .unlocked) {
            await storeOpened()
        }
    }

    private func takeLockInfo(_ read: StorageLockInfo?) {
        if lockInfo != read { lockInfo = read }
        if let read, read.saysAutolock { autolockDelay = read.autolockSeconds }
    }

    /// The accounts read again: the lists hear only of a change, once, whoever read it first.
    private func takeAccounts(_ read: [AccountRecord]) {
        guard accounts != read else { return }
        accounts = read
        accountsRevision &+= 1
    }

    /// The backend builds its log, setting, account and conn modules when the
    /// store opens; a frame for one of them before that is a Tcl bgerror
    /// ("delegates method ... to undefined component"), and is lost. They
    /// are there in `call` too (accounts.db is open; only the per-account
    /// stores are not), so a wake's call can take the settings and `conn`.
    ///
    /// A plaintext store is not open in this sense: it is one before its
    /// PIN (a fresh install, or what `storage destroy` leaves, where libtacky
    /// does not build those modules again), with no account to speak of; the
    /// PIN setup opens it.
    var isStoreOpen: Bool {
        storageStatus == .unlocked || storageStatus == .call
    }

    /// What a closed store could not take: the backend's log level, the
    /// privacy settings, and for an app on screen the sessions' resume and
    /// XEP-0352 state.
    private func storeOpened() async {
        guard let runtime else { return }
        #if DEBUG
            // The backend logs warnings only by default; a debug build wants
            // its MAM pages and OMEMO decisions in the console, and kept in
            // its log file (the cache directory's tacky.log): why a call was
            // ended before ringing is said only there, never in the app's log.
            await runtime.api.logSetLevel("debug")
            await runtime.api.logSetEnabled(true)
        #endif
        // The switches the backend keeps are read, not written.
        await reloadPrivacySwitches()
        await reloadPrivacyChoices(of: accounts.map(\.bareJID))
        await readMessageStyling()
        // A room's pin also lives in its bookmark, for the account's other clients.
        await RoomPinMirror.shared.attach(runtime)
        // said, not left to the default: the versions before the secret chats' screens wrote 0
        await runtime.api.settingSet("otr_enabled", value: "1")
        // No direct file transfers in this app: an incoming offer is never
        // accepted by itself (no size passes a cap of 0), and none of ours
        // offers the device's own address.
        await runtime.api.settingSet("file_transfer_p2p", value: "0")
        await runtime.api.settingSet("attachment_autofetch_max", value: "0")
        if isForeground {
            await runtime.resumeAccounts()
            await runtime.setApplicationActive(true)
            await IdleReport.shared.cameBack(self)
        }
    }

    /// The accounts are read as the store opens; from then on their events keep them.
    private func resolveRootState(rereadingAccounts: Bool) async throws -> RootState {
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
            // A fresh install: the store is encrypted with this device's
            // keys first (`setupDeviceLock`), behind the system's own lock.
            // A store found plaintext beside its keyrings goes the same way,
            // the person told (`StorageNotices`).
            takeLockInfo(nil)
            if let info = try? await runtime.api.storageLockInfo() {
                storageNotices.take(info)
            }
            return .setupLock

        case .locked:
            takeLockInfo(try? await runtime.api.storageLockInfo())
            return .locked

        case .call where closedWhileAway && mainKeyHold.isHeld:
            // Closed while the phone was locked or the app away: the
            // screens stay as they are (the open chat, the scroll, the tab)
            // and the messages open again by themselves as the app comes
            // back (`reopenAfterAway`).
            takeLockInfo(nil)
            return rootState

        case .call:
            // The call tier alone, opened by a background wake (K1) for a
            // call answered on the lock screen: the messages are not open,
            // and nobody has passed the lock screen. The UI never shows in
            // `call`; the PIN or Face ID opens the main tier beside the call.
            takeLockInfo(try? await runtime.api.storageLockInfo())
            return .locked

        case .unlocked:
            // Opened by a background wake, not by the person (an unsplit
            // store, which the wake opens whole): the lock screen stays (H2).
            guard pinGatePassed else {
                takeLockInfo(try? await runtime.api.storageLockInfo())
                return .locked
            }
            takeLockInfo(nil)
            if rereadingAccounts || accounts.isEmpty { takeAccounts(try await runtime.accounts()) }
            let availability = AccountsAvailability(accounts: accounts)
            return availability == .someEnabled ? .main : .welcome(availability)

        case .pendingEncrypt, .pendingDecrypt, .other:
            throw XMPPError(.internalError, "Unexpected storage state: \(status)")
        }
    }
}

// MARK: - PIN and the storage gate
extension AppEnvironment {
    /// What a PIN unlock came to (`unlock(pin:)`).
    enum PinUnlockResult: Equatable {
        case opened
        /// The backend refused, in its words ("incorrect pin"): a miss,
        /// which `AppPinPolicy` counts.
        case refused(String)
        /// Face ID, Touch ID or the passcode did not confirm the person, or
        /// the key behind them did not open: not a PIN miss. Empty when the
        /// person cancelled the sheet.
        case notPresent(String)
    }

    /// The person did not confirm (`askForThePerson`), with the words to show.
    private struct PresenceDeclined: Error {
        let text: String
    }

    /// The sheet's line for the one prompt of an unlock or of the PIN setup.
    private static var presenceReason: String {
        String(localized: "PinCode.biometrics.reason", defaultValue: "Unlock another.im")
    }

    /// A fresh install, as the Android app sets one up: no PIN of the app's
    /// own, the phone's lock instead. The store is encrypted with this
    /// device's key as its only slot (K1, `AppDeviceKey`; `storage encrypt
    /// -key`), which a call answered on the lock screen opens, and split in
    /// two tiers: every account's own store goes under K2 (`AppPresenceKey`),
    /// which the Secure Enclave releases only to Face ID, Touch ID or the
    /// iPhone passcode. The one prompt comes before anything is written, so
    /// a cancelled one leaves a plaintext store to try again with. A phone
    /// with no passcode cannot ask for the person: its store stays one tier
    /// under K1, and the first unlock after a passcode is set splits it.
    /// Returns the error text (empty for a cancelled sheet), or nil.
    @discardableResult
    func setupDeviceLock() async -> String? {
        // The passcode sheet sends the app inactive and back; coming back to
        // the front must not lock the store this setup has just opened
        // (`relockAfterBackgroundWake`).
        personUnlocking = true
        defer { personUnlocking = false }
        do {
            let runtime = try xmppRuntime()
            let deviceKey = try AppDeviceKey.loadOrCreate()
            var presenceKey: Data?
            if presence.isAvailable() {
                let context = LAContext()
                try await askForThePerson(context, policy: .deviceOwnerAuthentication)
                // As at the unlock of an unsplit store (`presenceKey`): a key
                // the device will not make leaves the store one tier, and the
                // next unlock tries the split again.
                do {
                    presenceKey = try presence.loadOrCreate(context)
                } catch {
                    logger.log("[storage]", .error, "no presence key: the store stays one tier", error: error)
                }
            }
            try await runtime.api.storageEncrypt(deviceKey: deviceKey)
            if let presenceKey {
                // A store of no accounts yet: the split has nothing to
                // re-encrypt, only the main keyring to write.
                try await runtime.api.storageSplit(mainKey: presenceKey)
                mainKeyHold.hold(presenceKey)
            }
            await turnAutolockOff(runtime)
            pinGatePassed = true
            storageNotices.plaintextHandled()
            await onUnlocked()
            return nil
        } catch let declined as PresenceDeclined {
            return declined.text
        } catch {
            logger.log("[storage]", .error, "device lock setup failed", error: error)
            await refreshAppState()
            return XMPPError.from(error).message
        }
    }

    /// Open the store with the PIN, and Face ID, Touch ID or the passcode
    /// for K2 in the same unlock: one `LAContext`, evaluated once, is what
    /// the enclave takes for the key, so the person sees one sheet. From
    /// `locked` the request opens both tiers; from `call` (a call answered
    /// on the lock screen, perhaps still on) it opens the main tier beside
    /// the call, which libtacky keeps on its session until it ends. An
    /// unsplit store is split right after (`onSplitting` lets the PIN screen
    /// say so: every account's store is re-encrypted).
    func unlock(pin: String, onSplitting: (() -> Void)? = nil) async -> PinUnlockResult {
        await locking?.value
        personUnlocking = true
        defer { personUnlocking = false }
        do {
            let runtime = try xmppRuntime()
            if let refusal = try await relockForThePerson(runtime) {
                return .refused(refusal)
            }
            let info = try await runtime.api.storageLockInfo()
            // The PIN always goes with the request, from `locked` and from
            // `call` alike: libtacky checks it against the call tier's
            // keyring whenever the main tier's has no PIN slot to check it
            // against (a store split by a biometric unlock, until a PIN
            // unlock adds one), and adds that slot from the same request.
            // Until the review of 2026-10-20 a PIN typed from `call` with
            // a call on was left out and K2 alone sent, so any six digits
            // opened the app and counted as a right PIN; and with no call
            // on the store was locked first, dropping the call tier's
            // sessions, only to have the PIN checked.
            let deviceKey = info.hardware.contains("pin") ? try AppDeviceKey.load() : nil
            if info.hardware.contains("pin"), deviceKey == nil {
                // The PIN slot is bound to a key this device no longer has
                // (a restore onto another phone, a wiped Keychain): no PIN
                // opens it here, so it is no miss, and "Wrong PIN" would lie.
                return .notPresent(String(
                    localized: "PinCode.deviceKeyGone",
                    defaultValue: "The key for your PIN is gone. “Forgot PIN?” starts over"
                ))
            }
            let context = LAContext()
            if info.split || presence.isAvailable() {
                try await askForThePerson(context, policy: .deviceOwnerAuthentication)
            }
            let presenceKey = try presenceKey(context, split: info.split)
            try await runtime.api.storageUnlock(pin: pin, deviceKey: deviceKey, mainDeviceKey: presenceKey, mainKey: presenceKey)
            if !info.split, let presenceKey {
                await splitAfterUnlock(runtime, onSplitting: onSplitting) {
                    try await runtime.api.storageSplit(pin: pin, deviceKey: deviceKey, mainKey: presenceKey, mainDeviceKey: presenceKey)
                }
            }
            await dropThePin(runtime, presenceKey: presenceKey)
            if let presenceKey { mainKeyHold.hold(presenceKey) }
            closedWhileAway = false
            pinGatePassed = true
            await onUnlocked()
            return .opened
        } catch let declined as PresenceDeclined {
            return .notPresent(declined.text)
        } catch {
            logger.log("[storage]", .warn, "unlock failed", error: error)
            return .refused(XMPPError.from(error).message)
        }
    }

    /// Whether the phone's own lock opens the store: its device slots open
    /// everything (K1, and K2 on a split store). False only for a store set
    /// up with a PIN whose device slots are missing, which the PIN opens once
    /// (`unlock(pin:)`) and then gives the device slots.
    var canUnlockWithDevice: Bool {
        lockInfo?.deviceSlotOpensEverything ?? true
    }

    /// The person's unlock, the system's sheet alone (Face ID or Touch ID,
    /// the iPhone passcode when they fail or are off), then the device
    /// slots: K1 for the call tier (not asked again from `call`) and K2 from
    /// the same context for the main tier. A phone with no passcode and an
    /// unsplit store has nobody to ask: K1 opens it. An unsplit store is
    /// split right after with K2 alone, and a PIN from before is removed.
    /// Returns the error text, nil on success, empty when the person
    /// cancelled the sheet.
    @discardableResult
    func unlockWithDevice(onSplitting: (() -> Void)? = nil) async -> String? {
        if let locking {
            await locking.value
            // the screen that asked is gone: the one in its place asks
            guard !Task.isCancelled else { return "" }
        }
        let context = LAContext()
        personUnlocking = true
        defer { personUnlocking = false }
        do {
            let runtime = try xmppRuntime()
            let info = try await runtime.api.storageLockInfo()
            if info.split || presence.isAvailable() {
                try await askForThePerson(context, policy: .deviceOwnerAuthentication)
            }
            guard let deviceKey = try AppDeviceKey.load() else {
                return String(
                    localized: "DeviceLock.deviceKeyGone",
                    defaultValue: "The key to your messages is gone. Start over to use the app"
                )
            }
            if let refusal = try await relockForThePerson(runtime) {
                return refusal
            }
            let presenceKey = try presenceKey(context, split: info.split)
            try await runtime.api.storageUnlock(deviceKey: deviceKey, mainKey: presenceKey)
            if !info.split, let presenceKey {
                await splitAfterUnlock(runtime, onSplitting: onSplitting) {
                    try await runtime.api.storageSplit(mainKey: presenceKey)
                }
            }
            await dropThePin(runtime, presenceKey: presenceKey)
            if let presenceKey { mainKeyHold.hold(presenceKey) }
            closedWhileAway = false
            pinGatePassed = true
            await onUnlocked()
            return nil
        } catch let declined as PresenceDeclined {
            return declined.text
        } catch {
            logger.log("[storage]", .warn, "device unlock failed", error: error)
            // libtacky's WRONG_KEY: a slot opened, but the store's files do
            // not decrypt with what it gave (a store another build of the app
            // changed, a restore from elsewhere). Nothing on this phone opens
            // it any more, so the way out is named rather than the raw words.
            let message = XMPPError.from(error).message
            guard message.contains("storage key is incorrect") else { return message }
            return String(
                localized: "DeviceLock.wrongKey",
                defaultValue: "This iPhone can no longer open your messages. “Can’t unlock?” starts over"
            )
        }
    }

    /// The app has no PIN of its own any more (the phone's lock is the
    /// lock, as on Android): a store set up with one loses it at the
    /// person's first unlock, once the device slots open everything without
    /// it. A store whose device slots are missing gets them first (K1, and
    /// K2 on a split store); with no K2 to give a split store's messages,
    /// the PIN stays, as the one thing that opens them. A failure is logged
    /// and tried again at the next unlock.
    private func dropThePin(_ runtime: XMPPRuntime, presenceKey: Data?) async {
        do {
            let info = try await runtime.api.storageLockInfo()
            guard info.hasPin || info.mainSlots.contains("pin") else { return }
            if !info.deviceSlotOpensEverything {
                if info.split, presenceKey == nil { return }
                let deviceKey = try AppDeviceKey.loadOrCreate()
                try await runtime.api.storageSetDeviceKey(deviceKey, mainKey: info.split ? presenceKey : nil)
            }
            try await runtime.api.storageClearPin()
            AppPinPolicy.recordSuccess()
            logger.log("[storage]", .info, "the PIN slot was removed: the phone's lock opens the store")
        } catch {
            logger.log("[storage]", .warn, "the PIN slot was kept", error: error)
        }
    }

    /// The one prompt of a person's unlock. Throws `PresenceDeclined` with
    /// the words to show: none when the person cancelled.
    private func askForThePerson(_ context: LAContext, policy: LAPolicy) async throws {
        do {
            try await presence.authenticate(context, policy, Self.presenceReason)
        } catch {
            if let refusal = error as? LAError {
                switch refusal.code {
                case .userCancel, .systemCancel, .appCancel, .userFallback:
                    throw PresenceDeclined(text: "")

                case .passcodeNotSet:
                    throw PresenceDeclined(text: String(
                        localized: "DeviceLock.presence.noPasscode",
                        defaultValue: "Turn on the iPhone passcode in Settings"
                    ))

                default:
                    break
                }
            }
            logger.log("[storage]", .warn, "the person was not confirmed", error: error)
            throw PresenceDeclined(text: String(
                localized: "PinCode.presence.failed",
                defaultValue: "Couldn’t confirm it’s you"
            ))
        }
    }

    /// K2 from a context the person evaluated. A split store needs it: a
    /// key that is gone (or that the enclave will not open) is said so, and
    /// is not a PIN miss. An unsplit store gets one made, for the split that
    /// follows the unlock -- unless the phone cannot ask for the person (no
    /// passcode) or the enclave would not make one: nil then, logged, and the
    /// store stays one tier as before.
    private func presenceKey(_ context: LAContext, split: Bool) throws -> Data? {
        if split {
            let key: Data?
            do {
                key = try presence.load(context)
            } catch {
                logger.log("[storage]", .error, "the presence key did not open", error: error)
                key = nil
            }
            guard let key else {
                throw PresenceDeclined(text: String(
                    localized: "DeviceLock.presence.missing",
                    defaultValue: "Couldn’t open your messages. “Can’t unlock?” starts over"
                ))
            }
            return key
        }
        guard presence.isAvailable() else { return nil }
        do {
            return try presence.loadOrCreate(context)
        } catch {
            logger.log("[storage]", .error, "no presence key: the store stays one tier", error: error)
            return nil
        }
    }

    /// The one-time move of an unsplit store to two tiers, on the person's
    /// first unlock after the update -- never on a background wake, since it
    /// needs K2 and K2 needs the person. libtacky stages it (every account's
    /// store re-encrypted under the new key, renamed in all at once, finished
    /// at the next start if the app dies on the way), and the sessions come
    /// back after it with MAM catching up. The store is open already: a
    /// split that fails leaves it one tier, as it was, and the next unlock
    /// tries again.
    private func splitAfterUnlock(
        _ runtime: XMPPRuntime,
        onSplitting: (() -> Void)?,
        _ split: () async throws -> Void
    ) async {
        onSplitting?()
        do {
            try await split()
            logger.log("[storage]", .info, "store split into the call and main tiers")
        } catch {
            logger.log("[storage]", .error, "store split failed; it stays one tier", error: error)
        }
    }

    /// An unsplit store a background wake opened (`unlocked`, the device key
    /// alone) is locked again before the person unlocks it, since only an
    /// unlock checks the PIN -- unless a call is live on it, which locking
    /// would drop: then the words to show, and the store stays as it is
    /// until the call ends. Nil when the store was not `unlocked` or has been
    /// locked now. A split store never needs it: a wake opens its call tier
    /// only (`call`), and the person's unlock opens the main tier beside the
    /// call, which keeps it.
    private func relockForThePerson(_ runtime: XMPPRuntime) async throws -> String? {
        guard try await runtime.api.storageStatus() == .unlocked else { return nil }
        if calls?.hasLiveCall == true {
            return String(localized: "PinCode.callLive", defaultValue: "A call is on. Unlock when it ends")
        }
        try await runtime.api.storageLock()
        return nil
    }

    /// A store a background wake opened, with nobody past the lock screen
    /// and no call on it any more, is locked again: at rest it is as locked
    /// as it was before the call came (H2). `call` on a split store,
    /// `unlocked` on one from before the split; not while the person's own
    /// unlock runs, which opens it from `call`, nor under a push's wake still
    /// at work with the app away, which locks it itself as it ends.
    ///
    /// One at a time: a call's end asks twice at once (the ring's end and
    /// the call's), and the second `storage lock` of two was refused by a
    /// store the first had locked. Whoever asks meanwhile waits for the one
    /// at work, which judges by how things stand when the store answers.
    private func relockAfterBackgroundWake() async {
        if let relock {
            await relock.value
            return
        }
        let task = Task {
            await relockNow()
            // with its end, not after it: whoever asks next must not find a lock that is over
            relock = nil
        }
        relock = task
        await task.value
    }

    private func relockNow() async {
        var mayLock: Bool { (pushWakes == 0 || isForeground) && !pinGatePassed && !personUnlocking && calls?.hasLiveCall != true }
        guard mayLock, let runtime, let status = try? await runtime.api.storageStatus(), status == .unlocked || status == .call,
              // asked again: a push's wake, a ring or the person's unlock may have begun while the store answered
              mayLock
        else { return }
        do {
            try await runtime.api.storageLock()
        } catch {
            logger.log("[storage]", .error, "relock after a background wake failed", error: error)
        }
    }

    /// Open the store without the person, for a wake in the background: K1
    /// alone, which on a split store opens the call tier only (`call`) --
    /// the accounts sign in for the call, the messages stay closed.
    /// `pinGatePassed` is left as it is: the UI does not open with it.
    private func unlockInBackground() async throws {
        let runtime = try xmppRuntime()
        let status = try await runtime.api.storageStatus()
        guard status == .locked else { return }
        guard let deviceKey = try AppDeviceKey.load() else {
            throw XMPPError(.notFound, "No device key for a background unlock.")
        }
        try await runtime.api.storageUnlock(deviceKey: deviceKey)
        takeAccounts(try await runtime.accounts())
    }

    /// `rebuildingScreens` false for the silent reopen after a stay away:
    /// the screens built before it go on (`reopenAfterAway`).
    /// in a task of its own: the lock screen that asked is gone halfway, and its cancelled task would lose the reads
    private func onUnlocked(rebuildingScreens: Bool = true) async {
        await Task { await readUnlocked(rebuildingScreens: rebuildingScreens) }.value
    }

    private func readUnlocked(rebuildingScreens: Bool) async {
        openedDuringCall = calls?.hasLiveCall == true
        if rebuildingScreens {
            clientScopeRevision &+= 1
        }
        await refreshAppState()
        if let runtime {
            // a session kept up through the lock says nothing of itself, and the screens read again what came
            // meanwhile when it does; one that signs in now says so by itself
            await runtime.repeatReady(accounts.filter(\.enabled).map(\.bareJID))
        }
        // The devices that waited for the user's word while the app was not
        // listening: libtacky tells each once as it comes, and again only
        // when pulled.
        let enabled = accounts.filter(\.enabled).map(\.bareJID)
        await pullOMEMOPrompts(enabled)
        Task { await ownVerify.pull(enabled) }
        Task { await syncPushRegistrations() }
    }

    /// libtacky keeps the account of a call in the call tier through the person's unlock, and builds it full once the
    /// call is over (client.tcl `PromoteIfOver`), on the same stream and telling nobody: what the unlock could not read
    /// is read then
    private func readAfterCall() async {
        guard openedDuringCall, calls?.hasLiveCall != true, let runtime else { return }
        openedDuringCall = false
        for account in accounts where account.enabled {
            await waitForChats(of: account.bareJID, runtime: runtime)
        }
        // closed again meanwhile: the next opening reads it all
        guard pinGatePassed, !closedWhileAway else { return }
        await onUnlocked(rebuildingScreens: false)
        NotificationCenter.default.post(name: .appMessagesReopened, object: self)
    }

    /// bounded: the call's end comes a moment before the account is built again
    private func waitForChats(of account: BareJID, runtime: XMPPRuntime) async {
        for _ in 0..<20 {
            do {
                _ = try await runtime.api.bookmarksDefaultNick(account.rawValue)
                return
            } catch {
                guard (error as? TackyError)?.isMainTierClosed == true else { return }
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        logger.log("[storage]", .warn, "the account's chats did not open after the call", ["account": account.rawValue])
    }

    /// Lock now: the backend drops every session and the key. The lock screen comes first, as the backend may be long.
    func lock() async {
        if let locking {
            await locking.value
            return
        }
        pinGatePassed = false
        rootState = .locked
        clientScopeRevision &+= 1
        let task = Task {
            await lockNow()
            locking = nil
        }
        locking = task
        await task.value
    }

    private func lockNow() async {
        autolockAsk?.cancel()
        autolockAsk = nil
        mainKeyHold.drop()
        closedWhileAway = false
        await attachments?.lock()
        await calls?.terminateActiveCall()
        await endSecretChats()
        do {
            try await runtime?.api.storageLock()
        } catch {
            logger.log("[storage]", .error, "lock failed", error: error)
        }
        avatars.removeAll()
        await refreshAppState()
    }

    /// What the app keeps of the store's beside it, which a start over must not leave behind: the
    /// downloaded files, the avatar cache, the stickers' pictures and the callers' copy.
    nonisolated static func eraseLocalCopies() {
        let fileManager = FileManager.default
        var places: [URL] = []
        if let attachments = try? AppSharedPaths.attachmentsRootURL() { places.append(attachments) }
        if let support = try? AppSharedPaths.applicationSupportURL() { places.append(support.appendingPathComponent("avatars", isDirectory: true)) }
        places.append(fileManager.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Stickers", isDirectory: true))
        if let callers = CallerMirror.defaultURL() { places.append(callers) }
        for place in places where fileManager.fileExists(atPath: place.path) {
            try? fileManager.removeItem(at: place)
        }
    }

    /// Forgot the PIN: destroy the store -- every account, its history and
    /// its keys on this phone; the accounts stay on their servers -- and
    /// forget both device keys its PIN slots were bound to, so the app starts
    /// over at the PIN setup. The way out of a store no PIN opens, such as
    /// one restored onto another phone from a backup made before the profile
    /// was kept out of backups (review 2026-09-29, M3); `storage destroy`
    /// had no caller. Returns the error text, or nil.
    @discardableResult
    func resetStore() async -> String? {
        do {
            let runtime = try xmppRuntime()
            await calls?.terminateActiveCall()
            // the servers would go on pushing for accounts that are no longer here, and the lock screen naming who
            // writes to them: where the store is open, the call tier alone too, the targets are withdrawn, given a moment to go out, and in any
            // case the key their summaries are sealed to goes
            if (try? await runtime.api.storageStatus())?.isReadable == true, accounts.contains(where: \.enabled) {
                for account in accounts where account.enabled { await disablePushRegistration(for: account.bareJID) }
                try? await Task.sleep(for: .milliseconds(500))
            }
            try await runtime.api.storageDestroy()
            AppPushEncryption.reset()
            AppDeviceKey.reset()
            presence.reset()
            mainKeyHold.drop()
            closedWhileAway = false
            AppPinPolicy.recordSuccess()
            pinGatePassed = false
            accounts = []
            avatars.removeAll()
            forgetChatPlaces()
            forgetMirrors()
            menuBar.setUnread(false)
            Self.eraseLocalCopies()
            omemoLater.removeAll()
            clientScopeRevision &+= 1
            accountsRevision &+= 1
            await refreshAppState()
            return nil
        } catch {
            logger.log("[storage]", .error, "store reset failed", error: error)
            return XMPPError.from(error).message
        }
    }

    /// "Restore a backup" from the welcome screen, as anotherim-js's
    /// `state/backup.ts` does it: a backup made by this app on another
    /// device (sealed under its passphrase) or a portable XEP-0227 document
    /// and a passphrase to lock this device's storage with. `storage
    /// import` wants a fresh plaintext store, and the store here is
    /// encrypted with the device's keys before the welcome (`setupDeviceLock`),
    /// so a store with no account is destroyed first; there is nothing in
    /// it. The restored store comes up under the backup's passphrase and is
    /// then given what a fresh install has: K1's slot beside the passphrase,
    /// and the split, its main tier under K2 (and the passphrase, which stays
    /// a way in, as on the web). Inspected first, so a file that is not a
    /// backup is refused as that rather than as a wrong passphrase. A
    /// refused import leaves a fresh plaintext store, which goes under the
    /// device's keys again as at the setup. Returns the error text (empty
    /// for a cancelled sheet), or nil.
    func restoreBackup(from source: URL, passphrase: String) async -> String? {
        personUnlocking = true
        restoringBackup = true
        defer {
            personUnlocking = false
            restoringBackup = false
        }
        let copy: URL
        do {
            copy = try await Self.copyForRestore(source)
        } catch {
            logger.log("[storage]", .error, "the backup could not be read", error: error)
            return XMPPError.from(error).message
        }
        defer { try? FileManager.default.removeItem(at: copy) }
        do {
            let runtime = try xmppRuntime()
            guard accounts.isEmpty else {
                return String(localized: "Restore.error.hasAccounts", defaultValue: "Backups restore only onto a fresh install, and this one has accounts")
            }
            _ = try await runtime.api.storageInspectBackup(path: copy.path)
            // The person first, as at the setup: nothing is written if the
            // sheet is cancelled.
            let deviceKey = try AppDeviceKey.loadOrCreate()
            var presenceKey: Data?
            if presence.isAvailable() {
                let context = LAContext()
                try await askForThePerson(context, policy: .deviceOwnerAuthentication)
                do {
                    presenceKey = try presence.loadOrCreate(context)
                } catch {
                    logger.log("[storage]", .error, "no presence key: the restored store stays one tier", error: error)
                }
            }
            if try await runtime.api.storageStatus() != .plaintext {
                try await runtime.api.storageDestroy()
            }
            let summary: JSONValue
            do {
                summary = try await runtime.api.storageImport(path: copy.path, passphrase: passphrase)
            } catch {
                await encryptAgain(runtime, deviceKey: deviceKey, presenceKey: presenceKey)
                throw error
            }
            logger.log("[storage]", .info, "a backup was restored", ["accounts": "\(summary["accounts"].arrayValue.count)"])
            try await runtime.api.storageSetDeviceKey(deviceKey)
            if let presenceKey {
                do {
                    try await runtime.api.storageSplit(mainKey: presenceKey, passphrase: passphrase)
                    mainKeyHold.hold(presenceKey)
                } catch {
                    logger.log("[storage]", .error, "the restored store was not split; it stays one tier", error: error)
                }
            }
            await turnAutolockOff(runtime)
            // The backup brought the installation's settings with it: the
            // app's own go over them again.
            await storeOpened()
            pinGatePassed = true
            await onUnlocked()
            return nil
        } catch let declined as PresenceDeclined {
            return declined.text
        } catch {
            logger.log("[storage]", .error, "restore failed", error: error)
            return XMPPError.from(error).message
        }
    }

    /// A refused import leaves a fresh plaintext store: under the device's
    /// keys again, as `setupDeviceLock` leaves one, so the welcome stays.
    private func encryptAgain(_ runtime: XMPPRuntime, deviceKey: Data, presenceKey: Data?) async {
        guard (try? await runtime.api.storageStatus()) == .plaintext else { return }
        do {
            try await runtime.api.storageEncrypt(deviceKey: deviceKey)
            if let presenceKey {
                try await runtime.api.storageSplit(mainKey: presenceKey)
                mainKeyHold.hold(presenceKey)
            }
        } catch {
            logger.log("[storage]", .error, "the store was not encrypted again after a refused restore", error: error)
        }
    }

    /// A backup's copy a restore cut short by a kill left in tmp: the whole store, sealed or not, goes.
    nonisolated static func removeLeftoverRestoreCopies(in directory: URL = FileManager.default.temporaryDirectory) {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        for name in names where name.hasPrefix("restore-") {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    /// The file the picker gave, copied where the backend can open it (the
    /// picker's URL is security scoped and may be a provider's), off the main thread: a backup may be gigabytes.
    @concurrent private nonisolated static func copyForRestore(_ source: URL) async throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer {
            if scoped { source.stopAccessingSecurityScopedResource() }
        }
        let suffix = source.pathExtension.isEmpty ? "" : ".\(source.pathExtension)"
        let copy = FileManager.default.temporaryDirectory.appendingPathComponent("restore-\(UUID().uuidString)\(suffix)")
        try FileManager.default.copyItem(at: source, to: copy)
        return copy
    }

    /// A new store, or a restored one, has no auto-lock until the person
    /// chooses one. Unsaid, the delay is unknown again and the next return
    /// asks the backend.
    private func turnAutolockOff(_ runtime: XMPPRuntime) async {
        do {
            try await runtime.api.storageSetAutolock(seconds: 0)
            autolockDelay = 0
        } catch {
            autolockDelay = nil
        }
    }

    /// The auto-lock delay, kept by the backend and run by the app
    /// (`autolockIfAway`): 0 turns it off.
    func setAutolock(seconds: Int) async -> String? {
        do {
            try await runtime?.api.storageSetAutolock(seconds: seconds)
            autolockDelay = seconds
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
        let read = try await runtime.accounts()
        takeAccounts(read)
        return read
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

    /// The same with the connection named by hand (the sign-in's provider screen).
    func login(_ bareJID: BareJID, password: String, endpoint: AccountEndpoint) async throws {
        let runtime = try xmppRuntime()
        try await runtime.login(bareJID, password: password, endpoint: endpoint)
        await accountsDidChange(bareJID)
    }

    /// The provider's sign-in page for `jid` (OAuth), coming back to `redirect`.
    func oauthBegin(_ jid: BareJID, redirect: String) async throws -> URL {
        try await xmppRuntime().oauthBegin(jid, redirect: redirect)
    }

    /// The provider's page came back to `callback`: the account is added,
    /// enabled and connected; answers its JID.
    func loginWithOAuth(_ jid: BareJID, callback: URL) async throws -> BareJID {
        let added = try await xmppRuntime().loginWithOAuth(jid, callback: callback)
        await accountsDidChange(added)
        return added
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
        await syncPushRegistration(for: bareJID)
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
        // its push targets went with the switch (`disablePushRegistration`)
        if enabled { await syncPushRegistration(for: bareJID) }
    }

    /// Forget the account here; the server keeps it, and with `retiring` this device first leaves the account's
    /// OMEMO device lists: `account remove` leaves it on them, and contacts go on encrypting to a device that is gone
    /// (libtacky 1.5 `omemo retire`). Asked while the session is up and given a short time: offline, refused or not
    /// answered, the account goes all the same.
    /// `takingFolders`: the folders only this account has go from this device with it.
    func removeAccountLocally(_ account: AccountRecord, retiring: Bool = true, takingFolders: Bool = false) async throws {
        let runtime = try xmppRuntime()
        if calls?.activeAccount == account.bareJID {
            await calls?.terminateActiveCall()
        }
        if retiring, account.enabled {
            do {
                let done = try await runtime.api.omemoRetire(account.bareJID.rawValue)
                logger.log("[omemo]", .trace, "device retired at sign-out", ["jid": account.bareJID.rawValue, "ok": done ? "1" : "0"])
            } catch {
                logger.log("[omemo]", .warn, "device not retired at sign-out", ["jid": account.bareJID.rawValue], error: error)
            }
        }
        await disablePushRegistration(for: account.bareJID)
        await attachments?.suspendAccount(account.bareJID)
        if takingFolders { runtime.api.sync.leaveWithFolders(account.bareJID.rawValue) }
        await runtime.removeAccount(account.bareJID)
        await attachments?.removeAccount(account.bareJID)
        avatars.removeAccount(account.bareJID)
        forgetChatPlaces(of: account.bareJID)
        muteMirror.clear(account: account.bareJID.rawValue)
        try? muteMirror.save()
        await publishAccountsChange()
    }

    /// Delete the account at the server (XEP-0077), then forget it here.
    func unregisterAccount(_ account: AccountRecord) async throws {
        let runtime = try xmppRuntime()
        try await runtime.api.accountUnregister(account.bareJID.rawValue)
        // the account's lists went with it
        try await removeAccountLocally(account, retiring: false)
    }

    private func publishAccountsChange() async {
        _ = try? await reloadAccounts()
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
            logger.log("[push]", .error, "notification authorization failed", error: error)
        }
        UIApplication.shared.registerForRemoteNotifications()
        logger.log("[push]", .trace, "APNs registration requested")
    }

    func showUnread(_ byThread: [String: Int]) {
        unreadDue = AppUnreadMirror(chats: byThread)
        guard unreadSave == nil else { return }
        // one write at a time and the newest last, off the main thread: a catch-up counts several times a second
        unreadSave = Task {
            while let mirror = unreadDue {
                unreadDue = nil
                let failure = await Task.detached { () -> (any Error)? in
                    do { try mirror.save() } catch { return error }
                    return nil
                }.value
                if let failure { logger.log("[notify]", .error, "unread mirror save failed", error: failure) }
                try? await UNUserNotificationCenter.current().setBadgeCount(mirror.total)
            }
            unreadSave = nil
        }
    }

    func registerPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        if tokenHex == regularPushTokenHex {
            return
        }
        logger.log("[push]", .trace, "APNs token changed")
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.regular)
        #endif
        regularPushTokenHex = tokenHex
        await syncPushRegistrations()
    }

    func registerVoIPPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        if tokenHex == voIPPushTokenHex {
            return
        }
        logger.log("[push]", .trace, "VoIP token changed")
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        voIPPushTokenHex = tokenHex
        await syncPushRegistrations()
    }

    func invalidateVoIPPushToken() async {
        guard let voIPPushTokenHex else { return }
        logger.log("[push]", .warn, "VoIP token invalidated")
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        self.voIPPushTokenHex = nil
        await removePushTarget(voIPPushTokenHex)
    }

    func handleIncomingVoIPPush(_ encryptedEnvelope: String?) async {
        logger.log("[push]", .trace, "VoIP encrypted envelope received", ["bytes": String(encryptedEnvelope?.utf8.count ?? 0)])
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
            if case .callEnd(let end) = payload {
                await handleCallEndVoIPPush(end, calls: calls)
                return
            }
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
            logger.log("[push]", .error, "VoIP push payload decryption or parsing failed", error: error)
            await reportFailedIncomingVoIPPush()
        }

        await prepareForIncomingVoIPPush()
    }

    /// A call-end push on PushKit (mod_apush sends it there to a device it
    /// pushed the call to and whose session is not up): the ring stops at
    /// once. Apple's rule (PKPushRegistryDelegate, iOS 13+): every VoIP
    /// push is reported to CallKit as a call before its handler completes,
    /// or iOS terminates the app and, if it keeps failing, stops delivering
    /// its VoIP pushes. The one exemption is DTS guidance, not documented:
    /// while the app has an active call, a further push need not be
    /// reported. So the state is read after the ring was ended
    /// (`endRingFromPush`): when no call is left in CallKit -- the ring
    /// this push ended was the only one, or nothing rang -- a placeholder
    /// is reported under a fresh UUID and ended at once, the documented
    /// path. It is named after the caller, as it leaves a Recents entry.
    /// The backend is not brought up for it.
    private func handleCallEndVoIPPush(_ end: AppCallEndPush, calls: CallsModel) async {
        let held = await calls.endRingFromPush(end)
        #if DEBUG
            AppPushDiagnosticsStore.recordVoIPCallKit("callend id=\(end.sessionID) reason=\(end.reason.rawValue) held=\(held)")
        #endif
        logger.log("[push]", .trace, "VoIP call-end push", ["id": end.sessionID, "reason": end.reason.rawValue, "held": String(held)])
        guard !held else { return }
        await reportFailedIncomingVoIPPush(
            name: calls.callEndName(end),
            reason: end.reason == .retracted ? .unanswered : .answeredElsewhere
        )
    }

    /// A call-end push on the APNs token (a background push): the ring
    /// stops as on PushKit's, nothing to report.
    func handleCallEndPush(_ end: AppCallEndPush) async {
        guard let calls else { return }
        _ = await calls.endRingFromPush(end)
    }

    /// A push that says a message came for `account` and nothing more
    /// (PublicPush): the account connects in the background time iOS gives,
    /// and LocalNotices tells who wrote, by the chat's mute, in place of the
    /// extension's silent "New message". On a split store that the person
    /// left closed only the call tier opens, as for a call: `notify <Sealed>`
    /// says who, never what. A closed store of one tier stays closed. Where
    /// iOS does not run us, or the time runs out, the extension's notice
    /// stays. Whether the account settled.
    func handleSenderlessPush(account jid: String) async -> Bool {
        guard !isForeground, let account = try? BareJID(jid) else {
            // in front: a dead socket is found now, not at its next ping
            await runtime?.networkChanged()
            return false
        }
        var settled = false
        await whileLetRun("senderless-push") {
            settled = await catchUpForPush(account)
        }
        logger.log("[push]", .trace, "senderless push", ["jid": jid, "settled": settled ? "1" : "0"])
        return settled
    }

    /// A wake-up over the public path (`AppPushEnvelope.Unsealed.wake`): the
    /// account's server published something that has no body. A stock
    /// server says no more of a call or of a room's message (MUC/Sub), and
    /// says the same of every receipt, marker and chat state, so the account
    /// connects as for a message that names no chat: a call then rings from
    /// the session, through CallKit, and a message is told by LocalNotices
    /// under the chat's rules. No notice came with the push and none is
    /// posted for it, so a wake for a receipt leaves nothing behind. A call
    /// that rings or runs when the wake ends keeps its session and the
    /// store, and its own end puts them away (`onCallOver`). iOS runs the
    /// app for few of these and late (a background push of priority 5, none
    /// in Low Power Mode or after the app was swiped away), so a call on a
    /// stock server rings only when it does. Whether something came.
    func handleWakePush(account jid: String) async -> Bool {
        guard !isForeground, let account = try? BareJID(jid) else {
            await runtime?.networkChanged()
            return false
        }
        let start = ContinuousClock.now
        var settled = false
        await whileLetRun("wake-push") {
            settled = await catchUpForPush(account)
        }
        let came = localNotices.judgedLately(account: jid, within: .now - start) || calls?.hasLiveCall == true
        logger.log("[push]", .trace, "wake push", ["jid": jid, "settled": settled ? "1" : "0", "came": came ? "1" : "0"])
        return came
    }

    private func catchUpForPush(_ account: BareJID) async -> Bool {
        let start = ContinuousClock.now
        pushWakes += 1
        await bootstrap()
        guard let runtime else {
            pushWakes -= 1
            return false
        }
        if (try? await runtime.api.storageStatus()) == .locked, (try? await runtime.api.storageLockInfo())?.split == true {
            do {
                try await unlockInBackground()
            } catch {
                logger.log("[push]", .error, "senderless push: the call tier did not open", error: error)
            }
        }
        var settled = false
        if (try? await runtime.api.storageStatus())?.isReadable == true {
            // the wake is not the person: the presence it connects with says away since when they left
            if !isForeground {
                await runtime.setApplicationActive(false)
                await IdleReport.shared.sayAgain(self)
            }
            await runtime.api.connResume(account.rawValue)
            await runtime.networkChanged()
            settled = await PushWake.settle(
                limit: PushWake.limit - (.now - start),
                isWanted: { !self.isForeground },
                isSettled: { await runtime.isSettled(account) }
            )
            // with the messages open what is unread was told by name, or is muted. the call tier tells only some of
            // what comes, so there the push's own notice goes only when a message was judged just now: the push that
            // trails a burst (apushd sends one as its 10 s close) is for messages the wake before has told of
            if settled {
                let isOpen = (try? await runtime.api.storageStatus())?.isOpen == true
                if isOpen || localNotices.judgedLately(account: account.rawValue) {
                    ChatNotificationWithdrawal.withdraw(threads: [AppPushThread.senderless(account: account.rawValue)])
                }
            }
        }
        pushWakes -= 1
        // a call the session has just told of is still on its way to the ring: it is let ring or be refused first,
        // and one that rings keeps its session and the store until its own end (`onCallOver`)
        await calls?.incomingDecided()
        // away again, so the server pushes the next message; the last of several wakes does it
        guard pushWakes == 0, calls?.hasLiveCall != true else { return settled }
        if !isForeground { await suspendAccountsWhileAway() }
        // in front too: the wake may have opened the store after the return had locked it
        await relockAfterBackgroundWake()
        await closeLeftOpen()
        return settled
    }

    private func reportFailedIncomingVoIPPush(name: String = "another.im", video: Bool = false, reason: CXCallEndedReason = .failed) async {
        let callID = UUID()
        do {
            try await callKit.reportIncoming(callID: callID, name: name, video: video)
            callKit.reportEnded(callID: callID, reason: reason)
        } catch {
            logger.log("[push]", .error, "failed VoIP push CallKit report failed", ["call": callID.uuidString], error: error)
        }
    }

    /// A VoIP push: the call rings on what the push said (the push key
    /// alone), and the backend comes up. A split store opens its call tier
    /// for a ring (K1, `call`: accounts.db, never the messages), so the
    /// session is there to hear the call end -- another device of ours
    /// answering or declining it, the caller giving up -- and CallKit stops
    /// at once, not when the ring runs out; it locks again when the ring is
    /// over (`onCallOver`). A store of one tier stays locked until the
    /// person answers (`unlockToAnswer`): K1 would open its messages. One
    /// open already (the person is in the app) connects as before.
    func prepareForIncomingVoIPPush() async {
        logger.log("[push]", .trace, "VoIP push: preparing")
        await bootstrap()
        guard let runtime else { return }
        if calls?.hasLiveCall == true, (try? await runtime.api.storageStatus()) == .locked,
           (try? await runtime.api.storageLockInfo())?.split == true
        {
            do {
                try await unlockInBackground()
            } catch {
                logger.log("[push]", .error, "ring: the call tier did not open", error: error)
            }
            // The ring ended while the tier opened: nothing will lock it.
            await relockAfterBackgroundWake()
        }
        guard (try? await runtime.api.storageStatus())?.isReadable == true else { return }
        // a ring is not the person, as in `catchUpForPush`
        if !isForeground { await IdleReport.shared.sayAgain(self) }
        await runtime.resumeAccounts()
        await runtime.networkChanged()
    }

    /// The person answered a call the push rang while the store was locked:
    /// open it with the device key and bring the accounts up, so the call's
    /// propose arrives and is accepted. On a split store that is the call
    /// tier only (`call`): the accounts sign in with the calls' modules and
    /// no history, roster or OMEMO keys. The UI stays behind the PIN, and the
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
            logger.log("[push]", .error, "answer: unlock failed", error: error)
            return false
        }
        await runtime.resumeAccounts()
        await runtime.networkChanged()
        return true
    }

    /// The push module lives in the per-account stores: not in `call`.
    private func removePushTarget(_ node: String) async {
        guard let runtime, storageStatus?.isOpen == true else { return }
        for account in accounts where account.enabled {
            await runtime.api.pushRemoveTarget(account.bareJID.rawValue, serviceJID: AppPushConfiguration.serviceJID, node: node)
        }
    }

    private func syncPushRegistrations() async {
        guard runtime != nil, storageStatus?.isOpen == true else {
            logger.log("[push]", .trace, "push sync skipped: store not open")
            return
        }
        await removeReplacedPushTarget(current: regularPushTokenHex, key: "push.declaredToken.regular")
        await removeReplacedPushTarget(current: voIPPushTokenHex, key: "push.declaredToken.voIP")
        for account in accounts where account.enabled {
            await syncPushRegistration(for: account.bareJID)
        }
    }

    /// Removes the target of the token declared before this one, in this
    /// launch or an earlier one (iOS issued a new token, or this build was
    /// installed over one signed for the other APNs environment). libtacky
    /// keeps a declared target and enables it again on every fresh session,
    /// so a dead one stays registered: APNs answers it BadDeviceToken and
    /// the server drops the registration. A token declared by a build
    /// without this is not known here; deleting the app clears it.
    private func removeReplacedPushTarget(current: String?, key: String) async {
        guard let current else { return }
        let defaults = UserDefaults.standard
        if let previous = defaults.string(forKey: key), previous != current {
            logger.log("[push]", .trace, "replaced push token removed")
            await removePushTarget(previous)
        }
        defaults.set(current, forKey: key)
    }

    private func syncPushRegistration(for account: BareJID) async {
        await declarePushTargets(for: account)
        pushTroubles.look(account)
    }

    /// nil while the account is off or the store is shut
    private func pushStanding(of account: BareJID) async throws -> PushTroubles.Standing? {
        guard let runtime, storageStatus?.isOpen == true, accounts.contains(where: { $0.enabled && $0.bareJID == account }) else { return nil }
        let support = try await runtime.api.pushSupported(account.rawValue)
        let targets = try await runtime.api.pushTargetStates(account.rawValue)
        #if DEBUG
            for target in targets where target.state != "pending" && [regularPushTokenHex, voIPPushTokenHex].contains(target.node) {
                AppPushDiagnosticsStore.recordRegistration(
                    target.node == regularPushTokenHex ? .regular : .voIP,
                    account: account.rawValue, success: target.state == "registered", error: target.reason
                )
            }
        #endif
        // before a token has come this launch, the one declared last
        let callsNode = voIPPushTokenHex ?? UserDefaults.standard.string(forKey: "push.declaredToken.voIP")
        return PushTroubles.Standing(
            support: support, targets: targets.map { .init($0, callsNode: callsNode) }, hasToken: regularPushTokenHex != nil
        )
    }

    /// Declare both targets (APNs, PushKit) to the backend's push module,
    /// which persists the intent and re-sends them together on every fresh
    /// session so the server correlates them (push.tcl, D7: the app's own
    /// X25519 key rides along and the extension keeps decrypting). Each
    /// target names its own apushd module (`AppPushConfiguration`): the
    /// PushKit token can only be delivered through a `voip` module, and
    /// mod_apush sends it calls only (`apushCalls: only`).
    ///
    /// An account whose server does not have push.another.im as its own, or
    /// runs no mod_apush, takes the public path (`PublicPush`), once that is
    /// known: until then what was declared before stands.
    private func declarePushTargets(for account: BareJID) async {
        guard let runtime else { return }
        switch await pushWay(of: account, runtime: runtime) {
        case .own:
            break

        case .public:
            await syncPublicPush(for: account, runtime: runtime)
            return

        case .undecided:
            logger.log("[push]", .trace, "push waits for the server's services", ["jid": account.rawValue])
            return
        }
        var registrations: [(token: String, isVoIP: Bool)] = []
        if let regularPushTokenHex {
            registrations.append((regularPushTokenHex, false))
        }
        if let voIPPushTokenHex {
            registrations.append((voIPPushTokenHex, true))
        }
        guard !registrations.isEmpty else { return }

        let publicKey: String
        do {
            publicKey = try AppPushEncryption.publicKeyBase64()
        } catch {
            logger.log("[push]", .error, "push registration key failed", ["jid": account.rawValue], error: error)
            return
        }

        for registration in registrations {
            let options = AppPushConfiguration.registrationOptions(voIP: registration.isVoIP, encryptionPublicKey: publicKey)
            await runtime.api.pushSetTarget(
                account.rawValue,
                serviceJID: AppPushConfiguration.serviceJID,
                node: registration.token,
                options: options
            )
            logger.log(
                "[push]",
                .trace,
                "push target declared",
                [
                    "call_push": registration.isVoIP ? "exclusive" : "<none>",
                    "jid": account.rawValue,
                    "push_module": AppPushConfiguration.module(voIP: registration.isVoIP)
                ]
            )
        }
    }

    private func pushWay(of account: BareJID, runtime: XMPPRuntime) async -> PublicPush.Way {
        if !PublicPush.isHome(account.rawValue), !publicPush.isSwept(account.rawValue),
           let known = try? await runtime.api.searchServices(account.rawValue), !known.isEmpty
        {
            // a sweep that ended before we listened; an empty list may be one that has not
            publicPush.note(services: known.map(\.jid), account: account.rawValue)
        }
        await publicPush.askServer(account.rawValue, api: runtime.api)
        return publicPush.way(of: account.rawValue)
    }

    private func syncPublicPush(for account: BareJID, runtime: XMPPRuntime) async {
        guard storageStatus?.isOpen == true, accounts.contains(where: { $0.enabled && $0.bareJID == account }) else { return }
        // calls do not come this way, and an older build declared this token here
        if let voIPPushTokenHex {
            await runtime.api.pushRemoveTarget(account.rawValue, serviceJID: AppPushConfiguration.serviceJID, node: voIPPushTokenHex)
        }
        guard let regularPushTokenHex else { return }
        // for a server with a mod_apush of its own (`AppPushConfiguration.publicOptions`); without the key the bare
        // target still goes
        let envelopeKey: String?
        do {
            envelopeKey = try AppPushEncryption.publicKeyBase64()
        } catch {
            logger.log("[push]", .error, "push registration key failed", ["jid": account.rawValue], error: error)
            envelopeKey = nil
        }
        do {
            let registered = try await publicPush.register(
                account.rawValue, node: regularPushTokenHex, module: AppPushConfiguration.pushModule, envelopeKey: envelopeKey,
                api: runtime.api
            )
            logger.log("[push]", .trace, "public push target", ["jid": account.rawValue, "registered": registered ? "1" : "0"])
        } catch {
            #if DEBUG
                AppPushDiagnosticsStore.recordRegistration(.regular, account: account.rawValue, success: false)
            #endif
            logger.log("[push]", .error, "public push registration refused", ["jid": account.rawValue], error: error)
        }
    }

    private func disablePushRegistration(for account: BareJID) async {
        publicPush.forget(account: account.rawValue)
        pushTroubles.forget(account)
        guard let runtime else { return }
        // before a token has come this launch, the ones declared last (`removeReplacedPushTarget`)
        let defaults = UserDefaults.standard
        let nodes = [
            regularPushTokenHex ?? defaults.string(forKey: "push.declaredToken.regular"),
            voIPPushTokenHex ?? defaults.string(forKey: "push.declaredToken.voIP")
        ]
        for node in nodes.compactMap({ $0 }) {
            await runtime.api.pushRemoveTarget(account.rawValue, serviceJID: AppPushConfiguration.serviceJID, node: node)
        }
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.regular)
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
    }

    #if DEBUG
        func pushDiagnosticsSnapshot() async -> AppPushDiagnosticsSnapshot {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            let stored = AppPushDiagnosticsStore.snapshot()
            return AppPushDiagnosticsSnapshot(
                apsEnvironment: "development",
                authorization: Self.authorizationLabel(settings.authorizationStatus),
                alerts: Self.notificationSettingLabel(settings.alertSetting),
                sounds: Self.notificationSettingLabel(settings.soundSetting),
                regularToken: Self.shortPushToken(regularPushTokenHex),
                voIPToken: Self.shortPushToken(voIPPushTokenHex),
                serviceJID: AppPushConfiguration.serviceJID,
                pushModule: AppPushConfiguration.pushModule,
                voipPushModule: AppPushConfiguration.voipPushModule,
                regularCallPush: "<none> (normal-only)",
                voIPCallPush: "exclusive (call-only)",
                publicKeyFingerprint: (try? AppPushEncryption.publicKeyFingerprint()) ?? "unavailable",
                regularRegistration: stored.regularRegistration,
                voIPRegistration: stored.voIPRegistration,
                regularPush: stored.regularPush,
                regularDecrypt: stored.regularDecrypt,
                voIPPush: stored.voIPPush,
                voIPDecrypt: stored.voIPDecrypt,
                voIPCallKit: stored.voIPCallKit,
                voIPJMI: stored.voIPJMI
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
    }
#endif

// MARK: - Runtime events
extension AppEnvironment {
    private func startRuntimeEventConsumer(runtime: XMPPRuntime) {
        guard runtimeEventTask == nil else { return }
        storageNotices.start(runtime: runtime)
        localNotices.mutes = { [weak self] in self?.muteMirror ?? AppMuteMirror() }
        localNotices.hides = { [weak self] acc, room, nick, occupantID in
            guard let api = try? self?.api() else { return false }
            return await ChatHiddenSenders.hidesSender(api: api, acc: acc, room: room, nick: nick, occupantID: occupantID)
        }
        localNotices.blocks = { [weak self] acc, chat, occupantID in
            guard let self, let api = try? api(), let account = try? BareJID(acc) else { return false }
            return await PrivateChatBlock.blocks(api: api, acc: acc, chat: chat, occupantID: occupantID, blocked: blockedJIDs[account] ?? [])
        }
        localNotices.start(runtime: runtime)
        chatLooking.start(runtime: runtime)
        runtimeEventTask = Task { @MainActor [weak self] in
            let events = await runtime.events(where: AppEnvironment.handlesRuntimeEvent)
            for await event in events {
                guard let self else { return }
                await handleRuntimeEvent(event)
            }
        }
    }

    /// The kinds `handleRuntimeEvent` acts on, picked on the runtime.
    nonisolated static func handlesRuntimeEvent(_ event: XMPPEvent) -> Bool {
        switch event.kind {
        case .storageLocked, .storageUnlocked, .storageDestroyed, .accountAdded, .accountRemoved, .accountEnabled, .accountDisabled:
            return true

        case .chatListItem, .notifySettings, .certificateUntrusted, .backendDead, .blockingChanged:
            return true

        case .omemoNewDevice, .omemoFingerprintChanged, .omemoTrustChanged:
            return true

        case .historyChanged, .verifySession, .verifyUndecided:
            return true

        case .settingChanged(let key, _, _):
            return key == MessageStyling.settingKey || PrivacyChoice.changes(key)

        case .connectionState(.ready), .searchServices, .pushRefused, .pushAccepted:
            return true

        case .room(.destroyed), .room(.gone), .room(.joined):
            return true

        default:
            return WebxdcHost.wants(event)
        }
    }

    /// The accounts' comings and goings and the questions about their devices, in the order they were told, beside
    /// the events: an answer that does not come must not keep the lock waiting. A lock drops what is still being asked.
    private func promptLane(_ work: @escaping @MainActor (AppEnvironment) async -> Void) {
        let previous = lastPromptWork
        lastPromptWork = Task { [weak self] in
            await previous?.value
            if let self { await work(self) }
        }
    }

    /// Waits only for the store's own state, which the lock, the unlock and a start over must follow in order.
    private func handleRuntimeEvent(_ event: XMPPEvent) async {
        if HistorySync.wants(event) { historySync.handle(event) }
        if OwnVerify.wants(event) { ownVerify.handle(event) }
        if WebxdcHost.wants(event) { webxdc.handle(event, staysOpen: closedWhileAway) }
        switch event.kind {
        case .room(let roomEvent):
            if let account = event.account { destroyedRooms.apply(roomEvent, account: account.rawValue) }

        case .storageLocked where closedWhileAway:
            // The messages closed while away: the person stays past the lock
            // screen and the screens stay built; coming back opens them again
            // without asking. Prompts are asked again after it.
            dropOMEMOPrompts()
            await refreshAppState()

        case .storageLocked:
            if !personUnlocking {
                pinGatePassed = false
            }
            avatars.removeAll()
            blockedJIDs.removeAll()
            blockingAccounts.removeAll()
            forgetChatPlaces()
            dropPrivacyNotice()
            // Asked again by the pull after the next unlock.
            dropOMEMOPrompts()
            await refreshAppState()
            clientScopeRevision &+= 1

        case .storageUnlocked(let tier):
            // A background wake's unlock (the device key alone; `call` on a
            // split store) leaves the lock screen where it is: only the
            // person passing it opens the app (review 2026-09-29, H2), and
            // only the main tier is the app's.
            if tier != "call", rootState == .locked, pinGatePassed {
                await onUnlocked()
            }

        case .storageDestroyed:
            // A restore destroys the fresh store on its way and puts the
            // backup's in place (`restoreBackup`): no start over for that,
            // nor for an event that comes once the restore has ended.
            if restoringBackup { break }
            if let runtime, let status = try? await runtime.api.storageStatus(), status != .plaintext { break }
            // Fresh and plaintext now: the PIN setup (resetStore, or a
            // destroy from elsewhere).
            pinGatePassed = false
            forgetMirrors()
            webxdc.forgetAll()
            await refreshAppState()

        case .accountAdded, .accountRemoved, .accountEnabled, .accountDisabled:
            if let account = event.account { blockedJIDs[account] = nil }
            promptLane { env in
                _ = try? await env.reloadAccounts()
                Task { await env.reloadPrivacyChoices(of: env.accounts.map(\.bareJID)) }
                let enabled = Set(env.accounts.filter(\.enabled).map(\.bareJID))
                env.dropOMEMOPrompts { enabled.contains($0.account) }
                // An account switched on asks about what waited while it was off.
                if case .accountEnabled = event.kind, let account = event.account {
                    await env.pullOMEMOPrompts([account])
                    await env.ownVerify.pull([account])
                }
            }

        case .omemoNewDevice, .omemoFingerprintChanged:
            if let prompt = OMEMOPrompt(event) {
                promptLane { await $0.noteOMEMOPrompt(prompt) }
            }

        case .omemoTrustChanged(let jid, _):
            if let account = event.account {
                promptLane { await $0.recheckOMEMOPrompt(account: account, jid: jid) }
            }

        case .chatListItem(let entry):
            if let account = event.account {
                noteMute(account: account, entry: entry)
                // started again since the going away that ended it
                if entry.isLiveSecret { secretsLeft.remove(SecretChat.key(account.rawValue, entry.jid)) }
            }

        case .settingChanged(let key, let value, _) where key == MessageStyling.settingKey && event.account == nil:
            MessageStyling.keep(value)

        case .settingChanged(let key, _, let synced) where PrivacyChoice.changes(key):
            // another device's change comes with the account; a write
            // without one sets every account's value
            if let account = event.account, synced, key != PrivacyChoice.localKey {
                notePrivacySynced(account: account)
            }
            Task { await reloadPrivacyChoices(of: event.account.map { [$0] } ?? accounts.map(\.bareJID)) }

        case .connectionState(.ready):
            // the first read of the synced values comes after a sign-in
            if let account = event.account {
                Task { await reloadPrivacyChoices(of: [account]) }
                // the session tells of what came by name; a call's own session (the messages closed) does not, and
                // in the background iOS may stop us before it has (`handleSenderlessPush`)
                if isForeground, storageStatus?.isOpen == true {
                    ChatNotificationWithdrawal.withdraw(threads: [AppPushThread.senderless(account: account.rawValue)])
                }
            }

        case .searchServices(let services):
            guard let account = event.account else { break }
            if PublicPush.isHome(account.rawValue) {
                pushTroubles.look(account)
            } else {
                publicPush.note(services: services.map(\.jid), account: account.rawValue)
                Task { await syncPushRegistration(for: account) }
            }

        case .pushRefused, .pushAccepted:
            pushTroubles.handle(event)

        case .notifySettings(let jid, let muted, let mentions, let until):
            if let account = event.account {
                var mirror = muteMirror
                mirror.set(account: account.rawValue, jid: ChatEntry.stripJoin(jid), until: muted ? until : nil, mentions: mentions)
                saveMuteMirror(mirror)
            }

        case .certificateUntrusted(let certificate):
            noteUntrustedCertificate(certificate)

        case .blockingChanged(let list):
            if let account = event.account { noteBlocked(account: account, list: list) }

        case .backendDead(let reason):
            rootState = .failed(reason.isEmpty ? "The backend stopped." : reason)

        default:
            break
        }
    }

    /// NOTIFY.md §2: the extension cannot ask the backend, so the app keeps
    /// the mute list in the app-group container, from every chat row it sees.
    private func noteMute(account: BareJID, entry: ChatEntry) {
        // Most rows change nothing here: the copy and compare are skipped.
        guard entry.isMuted() || muteMirror.accounts[account.rawValue.lowercased()]?[entry.bareJID.lowercased()] != nil else { return }
        var mirror = muteMirror
        mirror.set(account: account.rawValue, jid: entry.bareJID, until: entry.isMuted() ? entry.mutedUntil : nil, mentions: entry.letsMentionsThrough)
        saveMuteMirror(mirror)
    }

    /// Feed the mirror from a whole chat list (the list screen calls this after `chatlist get`).
    func noteMutes(account: BareJID, entries: [ChatEntry]) {
        var mirror = muteMirror
        mirror.clear(account: account.rawValue)
        for entry in entries where entry.isMuted() {
            mirror.set(account: account.rawValue, jid: entry.bareJID, until: entry.mutedUntil, mentions: entry.letsMentionsThrough)
        }
        mirror.setRooms(account: account.rawValue, entries.filter(\.isRoom).map(\.bareJID))
        saveMuteMirror(mirror)
        localNotices.note(account: account, entries: entries)
    }

    /// where an account's chats were left goes with it; with no account, every chat's
    func forgetChatPlaces(of account: BareJID? = nil) {
        guard let account else {
            chatPlaces.removeAll()
            return
        }
        chatPlaces = chatPlaces.filter { !ChatPlace.isOf(account, key: $0.key) }
    }

    /// The store is gone: the copies kept for it while shut go with it.
    private func forgetMirrors() {
        muteMirror = AppMuteMirror()
        try? muteMirror.save()
        calls?.forgetCallers()
        showUnread([:])
        publicPush.forgetAll()
        pushTroubles.forgetAll()
        localNotices.forgetTold()
        IdleReport.shared.forget()
    }

    private func saveMuteMirror(_ mirror: AppMuteMirror) {
        guard mirror != muteMirror else { return }
        muteMirror = mirror
        do {
            try mirror.save()
        } catch {
            logger.log("[notify]", .error, "mute mirror save failed", error: error)
        }
    }

    /// An account's block list as read or heard (`blockedJIDs`).
    func noteBlocked(account: BareJID, list: [String], isHeard: Bool = true) {
        blockedJIDs[account] = Set(list.map(BlockedEntry.folded))
        if isHeard { blockingAccounts.insert(account) }
    }

    /// Whether Block… is offered: the menus' check, asking nothing.
    func supportsBlocking(_ account: BareJID) -> Bool {
        blockingAccounts.contains(account)
    }

    /// Whether a chat is muted, as the app last saw it.
    func isMuted(account: BareJID, jid: String) -> Bool {
        muteMirror.isMuted(account: account.rawValue, jid: ChatEntry.stripJoin(jid))
    }

    /// Settings' Mute all: every chat's notice silent on this device.
    var isAllMuted: Bool { muteMirror.isAllMuted() }

    /// When Mute all ends; `nil` when it is off or for ever.
    var allMutedUntil: Date? { muteMirror.allMutedUntil }

    /// Mute every chat for a while or for ever, or (`nil`) unmute them.
    /// Only the extension's mirror holds it: nothing goes to the server.
    func setMuteAll(_ choice: MuteChoice?) {
        var mirror = muteMirror
        mirror.setAll(seconds: choice?.untilSeconds, on: choice != nil)
        objectWillChange.send()
        saveMuteMirror(mirror)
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

    /// "Trust this certificate": pin exactly the one shown, and only while it
    /// is still the pending one (a changed certificate for the same host
    /// replaces it, and the person read the first).
    func trustPendingCertificate(_ shown: UntrustedCertificate) async throws {
        guard let certificate = pendingCertificate, certificate == shown else { return }
        if certificate.scope == .app {
            try await api().settingTrustCertificate(host: certificate.host, sha256: certificate.sha256)
        } else {
            // A sign-up's is answered for its domain the same way.
            try await api().accountTrustCertificate(certificate.account, host: certificate.host, sha256: certificate.sha256)
        }
        finishAnsweredCertificate(certificate)
    }

    /// "Ignore for 7 days": the certificate shown, on the pending host, for a week.
    func ignorePendingCertificate(_ shown: UntrustedCertificate) async throws {
        guard let certificate = pendingCertificate, certificate == shown else { return }
        if certificate.scope == .app {
            _ = try await api().settingIgnoreCertificateErrors(host: certificate.host, sha256: certificate.sha256)
        } else {
            _ = try await api().accountIgnoreCertificateErrors(certificate.account, host: certificate.host, sha256: certificate.sha256)
        }
        finishAnsweredCertificate(certificate)
    }
}

// MARK: - Lifecycle
extension AppEnvironment {
    /// `atLaunch`: the phase the first screen was drawn in, old by the end of the launch if the scene has changed since
    func handleScenePhase(_ phase: ScenePhase, atLaunch: Bool = false) async {
        if atLaunch, scenePhase != nil { return }
        #if targetEnvironment(macCatalyst)
        // In line with the power events: a wake or an unlock and the
        // window's `.active` can come together, and two `cameBack`s at once
        // would each open the messages again (`reopenAfterAway`).
        await enqueueMacLifecycle { [weak self] in await self?.applyScenePhase(phase) }.value
        #else
        await applyScenePhase(phase)
        #endif
    }

    private func applyScenePhase(_ phase: ScenePhase) async {
        scenePhase = phase
        updateLooking()
        switch phase {
        case .active:
            #if targetEnvironment(macCatalyst)
            macPower.windowHidden = false
            // A window can come forward while the screen is locked or the
            // Mac asleep; the unlock or the wake brings the app back then.
            guard macPower.isAtTheMac else { return }
            #endif
            await cameBack()

        case .background:
            #if targetEnvironment(macCatalyst)
            await macWindowHidden()
            #else
            await wentAway()
            #endif

        case .inactive:
            break

        @unknown default:
            break
        }
    }

    /// In use again: the app in front, or the Mac awake and unlocked. The
    /// auto-lock is checked, the messages closed while away open again, the
    /// accounts resume and the idle stamp is cleared. `onScreen` false is a
    /// Mac back with the app's window still hidden: the auto-lock waits for
    /// the window, and the server still hears we are not on screen.
    private func cameBack(onScreen: Bool = true) async {
        isForeground = true
        // before anything is awaited: a close of the messages still on its way is the stay's, not this return's
        returns &+= 1
        afterCallSuspend?.cancel()
        afterCallSuspend = nil
        calls?.setForeground(true)
        if onScreen {
            await autolockIfAway()
            AppSwitcherCover.hide()
        }
        await reopenAfterAway()
        await bootstrap()
        noticeTaps.hold(backgroundedAt != nil)
        await relockAfterBackgroundWake()
        if let runtime, isStoreOpen {
            await runtime.resumeAccounts()
            await runtime.setApplicationActive(onScreen)
            await IdleReport.shared.cameBack(self)
        }
    }

    /// The app went to the background: the auto-lock starts counting, the
    /// server hears we are not on screen and since when we are idle, the
    /// sockets drop (a live call's account stays) and the messages close
    /// after `awayCloseDelay`.
    private func wentAway() async {
        isForeground = false
        autolockAsk?.cancel()
        autolockAsk = nil
        calls?.setForeground(false)
        startAutolockCount()
        scheduleAwayClose()
        // ios may freeze the app any moment now: a suspend lost to it leaves the session up, and the server sends
        // the next call into the frozen socket instead of a push
        await whileLetRun("went-away") {
            await endSecretChats()
            await relockAfterBackgroundWake()
            await leaveScreen()
            await suspendAccountsWhileAway()
        }
    }

    /// away, a phone's sockets drop and the keys go with the open messages, while the other side still sees the device
    /// online and writes into nothing: it is told while there is a socket. so too wherever the messages close or the
    /// store locks (a Mac's locked screen or sleep, Lock now, the auto-lock): libtacky drops a secret chat's keys
    /// with the account's client and tells nobody. a Mac's window hidden stays connected and keeps them
    func endSecretChats() async {
        guard let runtime, let live = heldLiveSecrets?(), !live.isEmpty else { return }
        secretsLeft.formUnion(live.map { SecretChat.key($0.owner.rawValue, $0.chat) })
        for secret in live {
            // bounded: a lock or the messages' closing waits for it
            try? await runtime.api.otrEnd(secret.owner.rawValue, jid: secret.chat, timeout: .seconds(3))
            // a row from before the end, heard meanwhile, took it for started again
            secretsLeft.insert(SecretChat.key(secret.owner.rawValue, secret.chat))
        }
    }

    /// a call that rang or ran while the app was away brought the accounts up (`prepareForIncomingVoIPPush`); once
    /// no call is live or pending they are suspended again as `wentAway` does, so the server pushes the next call.
    /// the call's last stanzas are sent first and get `afterCallSuspendGrace` to go out; what the socket had not
    /// written stays in stream management's queue and goes on the next resume. the Mac keeps its own away (its sleep)
    private func suspendAfterCall() {
        #if !targetEnvironment(macCatalyst)
            guard !isForeground, calls?.hasLiveCall != true, afterCallSuspend == nil else { return }
            afterCallSuspend = Task { [weak self] in
                await self?.suspendAfterCallNow()
            }
        #endif
    }

    private func suspendAfterCallNow() async {
        await whileLetRun("after-call") {
            try? await Task.sleep(for: afterCallSuspendGrace)
            defer { afterCallSuspend = nil }
            guard !Task.isCancelled, !isForeground, calls?.hasLiveCall != true, let runtime else { return }
            // before the store is asked: one the call opened is locked again, and the time is kept all the same
            await leaveScreen()
            guard (try? await runtime.api.storageStatus())?.isReadable == true else { return }
            // a push's wake still at work is connected for what it came for, and suspends as it ends (`catchUpForPush`)
            guard pushWakes == 0, !isForeground else { return }
            await suspendAccountsWhileAway()
        }
    }

    /// the person answered, declined or hung up a call, on the system's screen too: in use while they are in it, else
    /// last active now. the Mac keeps its own away, as in `suspendAfterCall`
    private func personActedOnCall() async {
        #if !targetEnvironment(macCatalyst)
            if isForeground || calls?.isPersonInCall == true {
                await IdleReport.shared.cameBack(self)
            } else {
                await IdleReport.shared.wentAway(self, at: .now)
            }
        #endif
    }

    /// work done inside the time ios gives an app in the background, so it is not frozen halfway
    private func whileLetRun(_ name: String, _ work: () async -> Void) async {
        #if targetEnvironment(macCatalyst)
            await work()
        #else
            let task = BackgroundTaskBox()
            task.id = UIApplication.shared.beginBackgroundTask(withName: name) { MainActor.assumeIsolated { task.end() } }
            await work()
            task.end()
        #endif
    }

    /// From the first of the ways away (the background; on the Mac a hidden
    /// window, the lock and the sleep) to the return (`autolockIfAway`).
    private func startAutolockCount() {
        guard pinGatePassed else { return }
        if backgroundedAt == nil { backgroundedAt = .now }
        noticeTaps.hold(true)
    }

    /// Not on screen (XEP-0352) and, while away, our presence says since
    /// when (XEP-0319), sent ahead of a suspend. The time moves only if the
    /// person was here since it was last said.
    private func leaveScreen() async {
        if let runtime, isStoreOpen { await runtime.setApplicationActive(false) }
        if IdleReport.shared.inUse { await IdleReport.shared.wentAway(self, at: .now) }
    }

    private func suspendAccountsWhileAway() async {
        guard let runtime, isStoreOpen else { return }
        let activeAccount = calls?.activeAccount
        if calls?.hasLiveCall != true || activeAccount != nil {
            await runtime.suspendAccounts(excluding: activeAccount)
        }
    }

    // MARK: The Mac's sleep, wake, screen lock and hidden window

    /// A Mac window minimised, hidden or closed: off screen, but the app
    /// goes on as a Mac app does, connected, its messages open and its
    /// calls ringing. The server hears it is not on screen, and the
    /// auto-lock counts from here, as from a phone's background; the sleep
    /// and the lock are the Mac's away.
    private func macWindowHidden() async {
        macPower.windowHidden = true
        startAutolockCount()
        if let runtime, isStoreOpen { await runtime.setApplicationActive(false) }
    }

    /// The chats on screen are looked at only with the scene active and, on a Mac, the screen unlocked and awake.
    private func updateLooking() {
        chatLooking.setInFront(scenePhase == .active && macPower.isAtTheMac)
    }

    /// One step of the Mac's lifecycle after the one before it.
    @discardableResult
    private func enqueueMacLifecycle(_ step: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = macLifecycleQueue
        let task = Task {
            await previous?.value
            await step()
        }
        macLifecycleQueue = task
        return task
    }

    /// What the scene phase is on iPhone, for a Mac whose window stays
    /// `active` through a sleep. The lock is the phone's lock: the messages
    /// close and we go idle, while the connection stays up, so a call
    /// still rings and a network change is still followed. The sleep drops
    /// the sockets cleanly, so the server keeps the sessions and pushes at
    /// once instead of after its timeout. The wake resumes them and has
    /// them probed; the messages wait for the unlock if the screen is
    /// locked.
    private func handleMacPowerEvent(_ event: MacPowerEvents.Event) async {
        logger.log("[power]", .trace, "mac power event", ["event": "\(event)"])
        defer { updateLooking() }
        switch event {
        case .screenLocked:
            guard !macPower.screenLocked else { return }
            macPower.screenLocked = true
            guard !macPower.asleep else { return }
            startAutolockCount()
            await leaveScreen()
            await closeMainWhileAway()

        case .willSleep:
            guard !macPower.asleep else { return }
            macPower.asleep = true
            isForeground = false
            autolockAsk?.cancel()
            autolockAsk = nil
            startAutolockCount()
            if !macPower.screenLocked { await leaveScreen() }
            await suspendAccountsWhileAway()
            await closeMainWhileAway()

        case .didWake:
            guard macPower.asleep else { return }
            macPower.asleep = false
            isForeground = true
            if macPower.screenLocked {
                if let runtime, isStoreOpen { await runtime.resumeAccounts() }
            } else {
                await cameBack(onScreen: !macPower.windowHidden)
            }
            if let runtime, isStoreOpen { await runtime.networkChanged() }

        case .screenUnlocked:
            guard macPower.screenLocked else { return }
            macPower.screenLocked = false
            if !macPower.asleep { await cameBack(onScreen: !macPower.windowHidden) }
        }
    }

    /// How long the app may stay in the background with its messages open:
    /// a little under the half minute iOS gives it before it is suspended
    /// (a suspended app hears nothing, the phone's lock included).
    nonisolated static let awayCloseDelay: Duration = .seconds(20)
    /// What the close is given before the background time goes back: iOS allows some 30 s from the way out.
    nonisolated static let awayCloseBound: Duration = .seconds(6)

    /// The messages close while nobody can be looking at them, as on Android
    /// (DeviceLock.kt): when the phone locks, or after the app has stayed
    /// `awayCloseDelay` in the background. Only the main tier goes
    /// (`storage close_main`): K2 leaves libtacky's memory, the accounts go
    /// on in the call tier, so a call still rings, and what comes is kept
    /// sealed for the messages' next opening. Coming back opens them again
    /// without a prompt (`reopenAfterAway`). Not while a call is on, nor on
    /// a store with no K2 to reopen it (one tier, or no key held).
    ///
    /// The store is asked first, and a backend at work may answer after the
    /// person is back: a close decided while away is then dropped, or it
    /// would shut the messages under the chat they are reading, with nothing
    /// left to open them again before the next return (`returns`).
    func closeMainWhileAway() async {
        let asked = returns
        guard pinGatePassed, !closedWhileAway, mainKeyHold.isHeld, calls?.hasLiveCall != true, let runtime,
              (try? await runtime.api.storageStatus()) == .unlocked,
              (try? await runtime.api.storageLockInfo())?.split == true,
              // again after the answers: back in front, locked by the person, closed by the other of two askers
              asked == returns, pinGatePassed, !closedWhileAway, mainKeyHold.isHeld, calls?.hasLiveCall != true
        else { return }
        closedWhileAway = true
        await endSecretChats()
        // and once more before the request itself: the secret chats' ends are waited for too
        guard asked == returns, closedWhileAway else {
            if asked != returns { logger.log("[storage]", .info, "back before the messages closed: they stay open") }
            return
        }
        do {
            let reply = try await runtime.api.storageCloseMain()
            if reply.closed != true {
                logger.log("[storage]", .info, "the messages close once nothing is in the way", ["pending": reply.pending ?? ""])
            }
        } catch {
            // a request that ran out of time may still be done: the return opens the messages again unless the store says
            // they are open
            if (try? await runtime.api.storageStatus()) == .unlocked { closedWhileAway = false }
            logger.log("[storage]", .warn, "the messages did not close while away", error: error)
        }
    }

    /// The close after a stay in the background, inside the time iOS gives
    /// the app (a background task); coming back first cancels it.
    ///
    /// The time is given back when it is asked back and no later than
    /// `awayCloseBound` after the close began, whatever the backend has
    /// answered: iOS kills an app that holds a background task past its
    /// end, and one whose backend was at work did not answer `storage
    /// status` in the ten seconds left, was killed 31 s after it went away
    /// and came back locked. Frozen with the messages open is the lesser
    /// harm: the close goes on if its answers come when the process next
    /// runs, a wake closes what was left open (`closeLeftOpen`), and the
    /// return judges the auto-lock by the app's own count.
    private func scheduleAwayClose() {
        guard pinGatePassed, mainKeyHold.isHeld else { return }
        cancelAwayClose()
        awayBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "close-messages") { [weak self] in
            // at once: there is no time left to ask the store anything
            MainActor.assumeIsolated { self?.endAwayBackgroundTask() }
        }
        awayCloseTask = Task { [weak self] in
            try? await Task.sleep(for: self?.awayCloseWait ?? Self.awayCloseDelay)
            guard !Task.isCancelled else { return }
            let bound = Task { [weak self] in
                do { try await Task.sleep(for: Self.awayCloseBound) } catch { return }
                self?.logger.log("[storage]", .warn, "the messages are slow to close: the background time is given back")
                self?.endAwayBackgroundTask()
            }
            await self?.closeMainWhileAway()
            bound.cancel()
            self?.endAwayBackgroundTask()
        }
    }

    /// A wake finds the messages open long after the app went away: the
    /// close that was due did not get its answers before iOS froze the app.
    /// Done as the wake ends, with nothing else of it running.
    private func closeLeftOpen() async {
        guard !isForeground, pinGatePassed, !closedWhileAway, pushWakes == 0, calls?.hasLiveCall != true,
              let since = backgroundedAt, ContinuousClock.now - since >= awayCloseWait
        else { return }
        await closeMainWhileAway()
    }

    private func cancelAwayClose() {
        awayCloseTask?.cancel()
        awayCloseTask = nil
        endAwayBackgroundTask()
    }

    private func endAwayBackgroundTask() {
        guard awayBackgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(awayBackgroundTask)
        awayBackgroundTask = .invalid
    }

    /// Back in front after the messages closed while away: K2 from the hold
    /// opens them again (`unlock -mainKey` from `call`), with no prompt. A
    /// close still waiting (a call, a transfer) is cancelled instead. Where
    /// the hold gives nothing back, the lock screen asks the person. Every
    /// way out settles the root screen here: while closed it is `.loading`,
    /// which `bootstrap` would take for a first start.
    func reopenAfterAway() async {
        returns &+= 1
        cancelAwayClose()
        guard closedWhileAway, let runtime else { return }
        personUnlocking = true
        defer {
            personUnlocking = false
            closedWhileAway = false
        }
        let status = try? await runtime.api.storageStatus()
        if status == .unlocked {
            _ = try? await runtime.api.storageCloseMain(cancel: true)
            closedWhileAway = false
            await refreshAppState()
            return
        }
        guard status == .call, let key = mainKeyHold.release() else {
            mainKeyHold.drop()
            pinGatePassed = false
            closedWhileAway = false
            await refreshAppState()
            return
        }
        do {
            try await runtime.api.storageUnlock(deviceKey: nil, mainKey: key)
            closedWhileAway = false
            await onUnlocked(rebuildingScreens: false)
            // The screens kept read again what came while it was closed.
            NotificationCenter.default.post(name: .appMessagesReopened, object: self)
        } catch {
            logger.log("[storage]", .warn, "the messages did not open again by themselves", error: error)
            mainKeyHold.drop()
            pinGatePassed = false
            closedWhileAway = false
            await refreshAppState()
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
    ///
    /// The delay is the one the backend last said or was told
    /// (`autolockDelay`), and the time away is the app's own count, so the
    /// return waits for no answer: a backend at work on what came while the
    /// app was away answered `storage info` half a minute late, the ten
    /// seconds given it ran out, and the store was locked for a person back
    /// well within their delay. The backend is asked all the same, beside
    /// the return (`confirmAutolock`). Where the delay was never heard the
    /// return waits for it, the launch screen over the chats, and no answer
    /// locks the app: it says nothing of being open.
    private func autolockIfAway() async {
        guard let since = backgroundedAt else { return }
        guard pinGatePassed, calls?.hasLiveCall != true, let runtime else {
            backgroundedAt = nil
            return
        }
        let seconds: Int?
        if let known = autolockDelay {
            seconds = known
        } else {
            let info = try? await runtime.api.storageLockInfo(timeout: Self.autolockAnswerTimeout)
            seconds = info?.autolockSeconds
            if let info, info.saysAutolock { autolockDelay = info.autolockSeconds }
        }
        let away = ContinuousClock.now - since
        if let seconds, seconds <= 0 || away < .seconds(seconds) {
            // gone again while the backend was asked: the count goes on
            if isForeground {
                backgroundedAt = nil
                confirmAutolock(runtime, away: away, known: seconds)
            }
            return
        }
        backgroundedAt = nil
        guard pinGatePassed, calls?.hasLiveCall != true else { return }
        if seconds == nil {
            logger.log("[storage]", .warn, "no answer about the auto-lock: locked")
        }
        await lock()
    }

    /// the launch screen covers the chats while the backend is asked, so not the two minutes of any other request
    private static let autolockAnswerTimeout: Duration = .seconds(10)

    /// The return was judged by the delay the app remembered; the backend
    /// is asked beside it, for as long as any request, and while the app
    /// stays in front. A refusal or no answer at all is a store that says
    /// nothing of being open, and the app locks as it did when it waited for
    /// the answer. A delay other than the remembered one is taken, and locks
    /// if the stay away was past it. Dropped when the app goes away again
    /// (iOS stops the backend and the clock of its answer alike) and when
    /// the store is locked meanwhile.
    private func confirmAutolock(_ runtime: XMPPRuntime, away: Duration, known: Int) {
        autolockAsk?.cancel()
        autolockAsk = Task { [weak self] in
            let info = try? await runtime.api.storageLockInfo()
            guard let self, !Task.isCancelled, pinGatePassed, isForeground else { return }
            autolockAsk = nil
            if let info {
                guard info.saysAutolock else { return }
                let seconds = info.autolockSeconds
                autolockDelay = seconds
                guard seconds != known, seconds > 0, away >= .seconds(seconds) else { return }
            } else {
                logger.log("[storage]", .warn, "no answer about the auto-lock: locked")
            }
            guard calls?.hasLiveCall != true else { return }
            await lock()
        }
    }

    private func handleNetworkPathChange(_ change: NetworkPathChange) async {
        guard isForeground || calls?.hasLiveCall == true, isStoreOpen, let runtime else { return }
        logger.log("[network]", .trace, "path changed", ["from": change.previous.description, "to": change.current.description])
        await runtime.networkChanged()
    }
}

/// one background task, ended once, by the work's end or by the system's expiry, whichever comes first
@MainActor
private final class BackgroundTaskBox {
    var id = UIBackgroundTaskIdentifier.invalid

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

// MARK: - Logs
extension AppEnvironment {
    func logChatError(operation: String, owner: BareJID, dialog: BareJID, error: any Error) {
        let metadata = [
            "dialog": dialog.rawValue,
            "operation": operation,
            "owner": owner.rawValue
        ]
        logger.log("[chat]", .error, "operation failed", metadata, error: error)
    }

    private static func makeLogger() -> AppLogger {
        AppLogger()
    }

    /// Collect logs, its files, and the share of them (Settings > Debug)
    var logStore: AppLogStore {
        logger.store
    }
    // swiftlint:disable:next file_length
}
