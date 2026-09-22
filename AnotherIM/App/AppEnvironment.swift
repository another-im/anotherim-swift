import AnotherXMPPC
import SwiftUI
import UIKit
import UserNotifications

// MARK: - Vault state
struct CertificateDecisionRequest: Equatable, Identifiable {
    let clientID: XMPPClientID
    let account: BareJID
    let challenge: CertificateChallenge

    var id: String {
        "\(clientID.rawValue):\(challenge.id)"
    }
}

enum AccountsVaultState {
    case ready(AccountsVault)
    case failed(Error)

    var applicationSupportURL: URL {
        get throws {
            switch self {
            case .ready(let vault):
                return vault.applicationSupportURL

            case .failed(let error):
                throw error
            }
        }
    }
}

// MARK: - Environment init
@MainActor
final class AppEnvironment: ObservableObject {
    @Published private(set) var rootState: RootState
    @Published private(set) var accountsRevision: UInt64 = 0
    @Published private(set) var clientScopeRevision: UInt64 = 0
    @Published private(set) var certificateDecisionRequest: CertificateDecisionRequest?
    @Published private(set) var privacySettings: AppPrivacySettings
    @Published private(set) var interfaceSettings: AppInterfaceSettings
    @Published private(set) var attachmentSettings: AppAttachmentSettings
    @Published private(set) var avatars: AvatarService

    private(set) var vault: AccountsVaultState
    private(set) var store: AccountsStore?
    private let logger: AppLogger
    private var bootstrapTask: Task<Void, Never>?
    private var runtimeEventTask: Task<Void, Never>?
    private var certificateDecisionQueue: [CertificateDecisionRequest] = []
    private var regularPushTokenHex: String?
    private var voIPPushTokenHex: String?

    private let runtime: XMPPRuntime?
    private let callKit: CallKitController
    private(set) var calls: CallsModel?
    private let runtimeCreationError: Error?
    private let attachmentCreationError: Error?
    private let attachments: AttachmentService?
    private var networkChangeMonitor: NetworkChangeMonitor?
    private var isForeground = false

    private init(vault: AccountsVaultState, rootState: RootState, runtime: XMPPRuntime?, runtimeCreationError: Error?, logger: AppLogger) {
        self.vault = vault
        self.rootState = rootState
        self.logger = logger
        self.runtime = runtime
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
            let applicationSupportURL = try vault.applicationSupportURL
            guard let runtime else {
                throw runtimeCreationError ?? XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED)
            }
            let attachmentStore = try AttachmentStore(applicationSupportURL: applicationSupportURL)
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
    }

    static func makeDefault() -> AppEnvironment {
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PLAYGROUNDS"] == "1" {
            let error = XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED)

            return AppEnvironment(
                vault: .failed(error),
                rootState: .failed("Preview"),
                runtime: nil,
                runtimeCreationError: error,
                logger: makeLogger()
            )
        }
        do {
            let logger = AppEnvironment.makeLogger()
            return try AppEnvironment(
                vault: .ready(AccountsVault.makeDefault()),
                rootState: .loading,
                runtime: XMPPRuntime(logger: logger),
                runtimeCreationError: nil,
                logger: logger
            )
        } catch {
            let logger = AppEnvironment.makeLogger()
            return AppEnvironment(
                vault: .failed(error),
                rootState: .failed(error.localizedDescription),
                runtime: nil,
                runtimeCreationError: error,
                logger: logger
            )
        }
    }

    func xmppRuntime() throws -> XMPPRuntime {
        guard let runtime else {
            throw runtimeCreationError ?? XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED)
        }
        return runtime
    }

    func attachmentService() throws -> AttachmentService {
        guard let attachments else {
            throw attachmentCreationError
                ?? runtimeCreationError
                ?? XMPPError.from(code: AXC_STATUS_NOT_INITIALIZED)
        }
        return attachments
    }
}

// MARK: - Privacy settings
extension AppEnvironment {
    func setDeliveryReceiptsEnabled(_ enabled: Bool) async {
        privacySettings.deliveryReceipts = enabled
        privacySettings.save()
        await runtime?.setDeliveryReceiptsEnabled(enabled)
    }

    func setTypingStatusEnabled(_ enabled: Bool) {
        privacySettings.typingStatus = enabled
        privacySettings.save()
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
                    throw runtimeCreationError ?? XMPPError.from(code: AXC_STATUS_INTERNAL)
                }
                await attachments?.start()
                await runtime.setDeliveryReceiptsEnabled(privacySettings.deliveryReceipts)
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

    func retryBootstrap() async {
        rootState = .loading
        await bootstrap()
    }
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

// MARK: - Push notifications
extension AppEnvironment {
    func bootstrapPushNotifications() async {
        do {
            let granted = try await UNUserNotificationCenter.current().requestAuthorization(
                options: [.alert, .sound, .badge]
            )
            logger.log(
                "[push]",
                .trace,
                "notification authorization completed",
                ["granted": String(granted)]
            )
        } catch {
            logger.log(
                "[push]",
                .error,
                "notification authorization failed",
                ["error": String(describing: error)]
            )
        }
        UIApplication.shared.registerForRemoteNotifications()
        logger.log("[push]", .trace, "APNs registration requested")
    }

    func registerPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        if tokenHex == regularPushTokenHex {
            logger.log("[push]", .trace, "APNs token unchanged", ["token": tokenHex])
            return
        }

        let previousTokenHex = regularPushTokenHex
        logger.log("[push]", .trace, "APNs token changed", ["token": tokenHex])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.regular)
        #endif
        regularPushTokenHex = tokenHex
        if let previousTokenHex {
            await disablePushNode(previousTokenHex)
        }
        await syncPushRegistrations()
    }

    func registerVoIPPushToken(_ token: Data) async {
        let tokenHex = token.lowerHexString
        if tokenHex == voIPPushTokenHex {
            logger.log("[push]", .trace, "VoIP token unchanged", ["token": tokenHex])
            return
        }

        let previousTokenHex = voIPPushTokenHex
        logger.log("[push]", .trace, "VoIP token changed", ["token": tokenHex])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        voIPPushTokenHex = tokenHex
        if let previousTokenHex {
            await disablePushNode(previousTokenHex)
        }
        await syncPushRegistrations()
    }

    func invalidateVoIPPushToken() async {
        guard let voIPPushTokenHex else {
            logger.log("[push]", .trace, "VoIP token invalidation ignored: no token")
            return
        }
        logger.log("[push]", .warn, "VoIP token invalidated", ["token": voIPPushTokenHex])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        self.voIPPushTokenHex = nil
        await disablePushNode(voIPPushTokenHex)
        await syncPushRegistrations()
    }

    func handleIncomingVoIPPush(_ encryptedEnvelope: String?) async {
        logger.log(
            "[push]",
            .trace,
            "VoIP encrypted envelope received",
            ["envelope": encryptedEnvelope ?? "<nil>"]
        )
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
            await wakeForIncomingVoIPPush()
            return
        }

        do {
            let payload = try AppPushEncryption.decryptPayload(encryptedEnvelope)
            guard case .call(let callPush) = payload else {
                #if DEBUG
                    AppPushDiagnosticsStore.recordVoIPDecrypt("wrong payload kind=summary")
                #endif
                logger.log("[push]", .error, "summary payload received on VoIP push channel")
                await reportFailedIncomingVoIPPush()
                await wakeForIncomingVoIPPush()
                return
            }

            let media = callPush.media
                .map(\.rawValue)
                .sorted()
                .joined(separator: ",")
            #if DEBUG
                AppPushDiagnosticsStore.recordVoIPDecrypt(
                    "success kind=call id=\(callPush.sessionID) media=\(media)"
                )
            #endif
            logger.log(
                "[push]",
                .trace,
                "VoIP call payload decrypted",
                [
                    "from": callPush.sender,
                    "id": callPush.sessionID,
                    "media": media
                ]
            )

            let reported = await calls.reportIncomingVoIPPush(callPush)
            #if DEBUG
                AppPushDiagnosticsStore.recordVoIPCallKit(
                    "\(reported ? "reported" : "rejected") id=\(callPush.sessionID)"
                )
            #endif
            logger.log(
                "[push]",
                .trace,
                "VoIP push reported to CallKit",
                [
                    "id": callPush.sessionID,
                    "media": media,
                    "reported": String(reported),
                    "sender": callPush.sender
                ]
            )
            if !reported {
                await reportFailedIncomingVoIPPush(
                    name: callPush.sender,
                    video: callPush.media.contains(.video)
                )
            }
        } catch {
            #if DEBUG
                AppPushDiagnosticsStore.recordVoIPDecrypt("failed error=\(error)")
            #endif
            logger.log(
                "[push]",
                .error,
                "VoIP push payload decryption or parsing failed",
                [
                    "envelope": encryptedEnvelope,
                    "error": String(describing: error)
                ]
            )
            await reportFailedIncomingVoIPPush()
        }

        await wakeForIncomingVoIPPush()
    }

    private func reportFailedIncomingVoIPPush(
        name: String = "another.im",
        video: Bool = false
    ) async {
        let callID = UUID()
        do {
            try await callKit.reportIncoming(
                callID: callID,
                name: name,
                video: video
            )
            callKit.reportEnded(callID: callID, reason: .failed)
        } catch {
            logger.log(
                "[push]",
                .error,
                "failed VoIP push CallKit report failed",
                [
                    "call": callID.uuidString,
                    "error": error.localizedDescription
                ]
            )
        }
    }

    private func wakeForIncomingVoIPPush() async {
        logger.log("[push]", .trace, "VoIP background wake started")
        await bootstrap()
        guard let runtime else {
            logger.log("[push]", .error, "VoIP background wake failed: runtime unavailable")
            return
        }

        do {
            let applicationSupportURL = try vault.applicationSupportURL
            let accountStore: AccountsStore
            if let store {
                accountStore = store
            } else {
                guard case .ready(let vault) = vault else { return }
                accountStore = try await Task.detached(priority: .userInitiated) {
                    try vault.unlockForBackground()
                }.value
            }

            let accounts = try await accountStore.enabledAccounts()
            logger.log(
                "[push]",
                .trace,
                "VoIP background accounts loaded",
                ["count": String(accounts.count)]
            )
            for account in accounts {
                let state = await runtime.state(for: account.bareJID)
                guard state == .stopped else {
                    logger.log(
                        "[push]",
                        .trace,
                        "VoIP account bootstrap skipped",
                        ["jid": account.bareJID.rawValue, "state": String(describing: state)]
                    )
                    continue
                }
                do {
                    _ = try await bootstrapAccount(
                        account,
                        runtime: runtime,
                        applicationSupportURL: applicationSupportURL,
                        waitForBootstrap: false
                    )
                    logger.log(
                        "[push]",
                        .trace,
                        "VoIP account bootstrap queued",
                        ["jid": account.bareJID.rawValue]
                    )
                } catch {
                    logger.log(
                        "[push]",
                        .error,
                        "VoIP account bootstrap failed",
                        ["jid": account.bareJID.rawValue, "error": error.localizedDescription],
                        nil
                    )
                }
            }
        } catch {
            logger.log(
                "[push]",
                .error,
                "VoIP background unlock failed",
                ["error": error.localizedDescription],
                nil
            )
        }

        await runtime.resumeAccounts()
        logger.log("[push]", .trace, "VoIP background wake completed")
    }

    private func disablePushNode(_ node: String) async {
        guard let store, let runtime else {
            logger.log(
                "[push]",
                .trace,
                "push node cleanup skipped: store or runtime unavailable",
                ["node": node]
            )
            return
        }

        let accounts: [AccountRecord]
        do {
            accounts = try await store.enabledAccounts()
        } catch {
            logger.log(
                "[push]",
                .error,
                "push node cleanup failed to load accounts",
                ["error": String(describing: error), "node": node]
            )
            return
        }

        for account in accounts {
            let state = await runtime.state(for: account.bareJID)
            guard state.permitsOnlineActions else { continue }

            do {
                try await runtime.disablePush(
                    serviceJID: AppPushConfiguration.serviceJID,
                    node: node,
                    account: account.bareJID
                )
                logger.log(
                    "[push]",
                    .trace,
                    "stale push node disabled",
                    ["jid": account.bareJID.rawValue, "node": node]
                )
            } catch {
                logger.log(
                    "[push]",
                    .error,
                    "stale push node cleanup failed",
                    [
                        "error": error.localizedDescription,
                        "jid": account.bareJID.rawValue,
                        "node": node
                    ],
                    nil
                )
            }
        }
    }

    private func syncPushRegistrations() async {
        guard let store, let runtime else {
            logger.log("[push]", .trace, "push sync skipped: store or runtime unavailable")
            return
        }

        let accounts: [AccountRecord]
        do {
            accounts = try await store.enabledAccounts()
        } catch {
            logger.log(
                "[push]",
                .error,
                "push sync failed to load accounts",
                ["error": String(describing: error)]
            )
            return
        }

        for account in accounts {
            let state = await runtime.state(for: account.bareJID)
            guard state.permitsOnlineActions else {
                logger.log(
                    "[push]",
                    .trace,
                    "push sync skipped for offline account",
                    ["jid": account.bareJID.rawValue, "state": String(describing: state)]
                )
                continue
            }
            await syncPushRegistration(for: account.bareJID)
        }
    }

    private func syncPushRegistration(for account: BareJID) async {
        guard let runtime else { return }

        var registrations: [(token: String, isVoIP: Bool)] = []
        if let regularPushTokenHex {
            registrations.append((regularPushTokenHex, false))
        }
        if let voIPPushTokenHex {
            registrations.append((voIPPushTokenHex, true))
        }

        logger.log(
            "[push]",
            .trace,
            "push registration sync started",
            [
                "jid": account.rawValue,
                "registrations": registrations
                    .map { "\($0.isVoIP ? "voip" : "regular"):\($0.token)" }
                    .joined(separator: ",")
            ]
        )

        guard !registrations.isEmpty else {
            logger.log("[push]", .trace, "no push registrations to enable", ["jid": account.rawValue])
            return
        }

        let publicKey: String
        do {
            publicKey = try AppPushEncryption.publicKeyBase64()
        } catch {
            logger.log(
                "[push]",
                .error,
                "push registration key failed",
                ["jid": account.rawValue, "error": error.localizedDescription],
                nil
            )
            return
        }

        for registration in registrations {
            var options = [
                "fpushEncryptionPublicKey": publicKey,
                "pushModule": AppPushConfiguration.pushModule
            ]
            if registration.isVoIP {
                options["call-push"] = "exclusive"
            }

            #if DEBUG
                let diagnosticsChannel: AppPushDiagnosticsChannel =
                    registration.isVoIP ? .voIP : .regular
            #endif
            logger.log(
                "[push]",
                .trace,
                "enabling push registration",
                [
                    "call_push": registration.isVoIP ? "exclusive" : "<none>",
                    "jid": account.rawValue,
                    "module": AppPushConfiguration.pushModule,
                    "public_key": publicKey,
                    "token": registration.token
                ]
            )

            do {
                try await runtime.enablePush(
                    serviceJID: AppPushConfiguration.serviceJID,
                    node: registration.token,
                    options: options,
                    account: account
                )
                #if DEBUG
                    AppPushDiagnosticsStore.recordRegistration(
                        diagnosticsChannel,
                        account: account.rawValue,
                        success: true
                    )
                #endif
                logger.log(
                    "[push]",
                    .trace,
                    "push registration enabled",
                    [
                        "call_push": registration.isVoIP ? "exclusive" : "<none>",
                        "jid": account.rawValue,
                        "module": AppPushConfiguration.pushModule,
                        "token": registration.token
                    ]
                )
            } catch {
                #if DEBUG
                    AppPushDiagnosticsStore.recordRegistration(
                        diagnosticsChannel,
                        account: account.rawValue,
                        success: false,
                        error: error.localizedDescription
                    )
                #endif
                logger.log(
                    "[push]",
                    .error,
                    "push target registration failed",
                    [
                        "call_push": registration.isVoIP ? "exclusive" : "<none>",
                        "error": error.localizedDescription,
                        "jid": account.rawValue,
                        "module": AppPushConfiguration.pushModule,
                        "token": registration.token
                    ],
                    nil
                )
            }
        }
    }

    private func disablePushRegistration(for account: BareJID) async {
        guard let runtime else { return }
        do {
            try await runtime.disablePush(
                serviceJID: AppPushConfiguration.serviceJID,
                account: account
            )
            logger.log(
                "[push]",
                .trace,
                "push registration disabled",
                ["jid": account.rawValue]
            )
            #if DEBUG
                AppPushDiagnosticsStore.clearRegistration(.regular)
                AppPushDiagnosticsStore.clearRegistration(.voIP)
            #endif
        } catch {
            logger.log(
                "[push]",
                .error,
                "push disable failed",
                ["jid": account.rawValue, "error": error.localizedDescription],
                nil
            )
        }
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
            case .notDetermined:
                "not determined"
            case .denied:
                "denied"
            case .authorized:
                "authorized"
            case .provisional:
                "provisional"
            case .ephemeral:
                "ephemeral"
            @unknown default:
                "unknown"
            }
        }

        private static func notificationSettingLabel(_ setting: UNNotificationSetting) -> String {
            switch setting {
            case .notSupported:
                "not supported"
            case .disabled:
                "disabled"
            case .enabled:
                "enabled"
            @unknown default:
                "unknown"
            }
        }
    #endif
}

// MARK: - Certificate trust
extension AppEnvironment {
    func resolveCurrentCertificateDecision(approved: Bool) async {
        guard let request = certificateDecisionRequest, let runtime else { return }

        do {
            let operationID = if approved {
                try await runtime.approveCertificate(request.challenge, for: request.clientID)
            } else {
                try await runtime.rejectCertificate(request.challenge, for: request.clientID)
            }
            _ = try await runtime.waitForCompletion(operationID, clientID: request.clientID)
        } catch {
            logger.log(
                "[certificate]",
                .error,
                "certificate decision failed",
                [
                    "jid": request.account.rawValue,
                    "client": "\(request.clientID.rawValue)",
                    "challenge": "\(request.challenge.id)",
                    "error": error.localizedDescription
                ],
                nil
            )
        }

        finishCertificateDecision(request)
    }

    private func startRuntimeEventConsumer(runtime: XMPPRuntime) {
        guard runtimeEventTask == nil else { return }
        runtimeEventTask = Task { @MainActor [weak self] in
            let events = await runtime.events()
            for await event in events {
                guard let self else { return }
                handleCertificateEvent(event)
                if case .sessionReady = event.kind, let account = event.account {
                    await syncPushRegistration(for: account)
                }
            }
        }
    }

    private func handleCertificateEvent(_ event: XMPPEvent) {
        guard let account = event.account else { return }

        switch event.kind {
        case .certificateChallenge(let challenge):
            enqueueCertificateDecision(
                CertificateDecisionRequest(
                    clientID: event.clientID,
                    account: account,
                    challenge: challenge
                )
            )

        case .sessionReady, .disconnected:
            removeCertificateDecisions(for: event.clientID)

        default:
            break
        }
    }

    private func enqueueCertificateDecision(_ request: CertificateDecisionRequest) {
        if certificateDecisionRequest?.clientID == request.clientID {
            certificateDecisionRequest = request
            return
        }
        if certificateDecisionRequest?.id == request.id { return }
        if certificateDecisionQueue.contains(where: { $0.id == request.id }) { return }

        certificateDecisionQueue.removeAll { $0.clientID == request.clientID }
        if certificateDecisionRequest == nil {
            certificateDecisionRequest = request
        } else {
            certificateDecisionQueue.append(request)
        }
    }

    private func finishCertificateDecision(_ request: CertificateDecisionRequest) {
        guard certificateDecisionRequest?.id == request.id else { return }
        certificateDecisionRequest = certificateDecisionQueue.isEmpty
            ? nil
            : certificateDecisionQueue.removeFirst()
    }

    private func removeCertificateDecisions(for clientID: XMPPClientID) {
        certificateDecisionQueue.removeAll { $0.clientID == clientID }
        guard certificateDecisionRequest?.clientID == clientID else { return }
        certificateDecisionRequest = certificateDecisionQueue.isEmpty
            ? nil
            : certificateDecisionQueue.removeFirst()
    }
}

// MARK: - App state
extension AppEnvironment {
    func refreshAppState() async {
        do {
            rootState = try await resolveRootState()
        } catch {
            rootState = .failed(error.localizedDescription)
        }
    }

    private func resolveRootState() async throws -> RootState {
        switch vault {
        case .failed(let error):
            return .failed(error.localizedDescription)

        case .ready(let vault):
            if vault.state() == .needsSetup {
                return .setupPin
            }
            guard let store else {
                return .locked
            }

            let accounts = try await store.accounts()
            let availability = AccountsAvailability(accounts: accounts)
            return availability == .someEnabled ? .main : .welcome(availability)
        }
    }
}

// MARK: - PIN
extension AppEnvironment {
    @discardableResult
    func setupPin(_ pin: String) async -> String? {
        guard case .ready(let vault) = vault else {
            await refreshAppState()
            return nil
        }

        do {
            store = try await Task.detached(priority: .userInitiated) {
                try vault.setup(pin: pin)
            }.value
            await refreshAppState()
            return nil
        } catch {
            await refreshAppState()
            return error.localizedDescription
        }
    }

    @discardableResult
    func unlock(pin: String) async -> String? {
        guard case .ready(let vault) = vault else {
            await refreshAppState()
            return nil
        }

        do {
            let store = try await Task.detached(priority: .userInitiated) {
                try vault.unlock(pin: pin)
            }.value
            self.store = store

            let runtime = try xmppRuntime()
            let accounts = try await store.enabledAccounts()
            for account in accounts {
                do {
                    _ = try await bootstrapAccount(
                        account,
                        runtime: runtime,
                        applicationSupportURL: vault.applicationSupportURL,
                        waitForBootstrap: false
                    )
                } catch {
                    logger.log(
                        "[bootstrap]",
                        .error,
                        "account bootstrap failed",
                        [
                            "jid": "\(account.bareJID.rawValue)",
                            "error": "\(error.localizedDescription)"
                        ],
                        nil
                    )
                }
            }

            clientScopeRevision &+= 1
            await refreshAppState()
            return nil
        } catch {
            if let runtime {
                await runtime.removeAllClients()
            }
            store = nil
            rootState = .locked
            clientScopeRevision &+= 1
            return error.localizedDescription
        }
    }

    func lock() async {
        await attachments?.lock()
        await calls?.terminateActiveCall()
        if let runtime {
            await runtime.removeAllClients()
        }
        avatars.removeAll()
        certificateDecisionQueue.removeAll()
        certificateDecisionRequest = nil
        store = nil
        await refreshAppState()
        clientScopeRevision &+= 1
    }
}

// MARK: - Account cutover
extension AppEnvironment {
    func saveAndStartAccount(
        _ provisionalAccount: AccountRecord,
        provisionalClientID: XMPPClientID,
        onPromoted: @MainActor () async -> Void
    ) async throws {
        guard let store else {
            throw AccountsStoreError.missingAccount(provisionalAccount.bareJID.rawValue)
        }
        try await ensureAccountCanBeAdded(provisionalAccount.bareJID)

        let applicationSupportURL = try vault.applicationSupportURL
        let runtime = try xmppRuntime()
        let clientID = try await runtime.promoteClient(
            provisionalClientID,
            to: provisionalAccount,
            applicationSupportURL: applicationSupportURL
        )
        await onPromoted()

        var didInsertAccount = false
        do {
            logger.log(
                "[account.cutover]",
                .debug,
                "save started",
                ["jid": provisionalAccount.bareJID.rawValue],
                nil
            )
            _ = try await store.saveAccount(provisionalAccount)
            didInsertAccount = true
            logger.log(
                "[account.cutover]",
                .debug,
                "save completed",
                ["jid": provisionalAccount.bareJID.rawValue],
                nil
            )
            await attachments?.resumeAccount(provisionalAccount.bareJID)
            _ = try await runtime.connect(clientID)
            logger.log(
                "[account.cutover]",
                .debug,
                "regular connect queued",
                [
                    "jid": provisionalAccount.bareJID.rawValue,
                    "client": "\(clientID.rawValue)"
                ],
                nil
            )
        } catch {
            logger.log(
                "[account.cutover]",
                .error,
                "rollback",
                [
                    "jid": provisionalAccount.bareJID.rawValue,
                    "client": "\(clientID.rawValue)",
                    "error": error.localizedDescription
                ],
                nil
            )
            await attachments?.suspendAccount(provisionalAccount.bareJID)
            try? await runtime.removeClient(clientID)
            if didInsertAccount {
                try? await store.removeAccount(provisionalAccount.bareJID)
            }
            try? provisionalAccount.removeStorage(applicationSupportURL: applicationSupportURL)
            throw error
        }
        await publishAccountsChange()
        logger.log(
            "[account.cutover]",
            .debug,
            "published",
            ["jid": provisionalAccount.bareJID.rawValue],
            nil
        )
    }

    func discardProvisionalAccount(_ account: AccountRecord, clientID: XMPPClientID?) async {
        if let clientID, let runtime {
            try? await runtime.removeClient(clientID)
        }
        try? account.removeStorage(applicationSupportURL: vault.applicationSupportURL)
    }

    private func bootstrapAccount(
        _ account: AccountRecord,
        runtime: XMPPRuntime,
        applicationSupportURL: URL,
        waitForBootstrap: Bool
    ) async throws -> XMPPClientID {
        await attachments?.resumeAccount(account.bareJID)
        do {
            let clientID = try await runtime.addAccount(
                account,
                applicationSupportURL: applicationSupportURL
            )
            let operationID = try await runtime.connect(clientID)
            if waitForBootstrap {
                _ = try await runtime.waitForCompletion(operationID, clientID: clientID)
            }
            return clientID
        } catch {
            await attachments?.suspendAccount(account.bareJID)
            try? await runtime.removeAccount(account.bareJID)
            throw error
        }
    }
}

// MARK: - Account management
extension AppEnvironment {
    func accounts() async throws -> [AccountRecord] {
        guard let store else { return [] }
        return try await store.accounts()
    }

    func ensureAccountCanBeAdded(_ bareJID: BareJID) async throws {
        guard let store else {
            throw AccountsStoreError.missingAccount(bareJID.rawValue)
        }
        guard try await store.containsAccount(bareJID) == false else {
            throw AccountManagementError.alreadyExists(bareJID)
        }
    }

    func updateAccountStatusMessage(_ statusMessage: String?, for bareJID: BareJID) async throws {
        guard let store else {
            throw AccountsStoreError.missingAccount(bareJID.rawValue)
        }
        _ = try await store.setStatusMessage(statusMessage, for: bareJID)
        await publishAccountsChange()
    }

    func updateAccountPassword(_ password: String, for bareJID: BareJID) async throws {
        guard let store else {
            throw AccountsStoreError.missingAccount(bareJID.rawValue)
        }
        _ = try await store.setPassword(password, for: bareJID)
        await publishAccountsChange()
    }

    func setAccountEnabled(_ enabled: Bool, for bareJID: BareJID) async throws {
        guard let store else {
            throw AccountsStoreError.missingAccount(bareJID.rawValue)
        }
        let runtime = try xmppRuntime()
        let applicationSupportURL = try vault.applicationSupportURL

        if enabled {
            let account = try await store.setAccountEnabled(true, for: bareJID)
            do {
                await attachments?.resumeAccount(bareJID)
                let clientID = try await runtime.addAccount(
                    account,
                    applicationSupportURL: applicationSupportURL
                )
                _ = try await runtime.connect(clientID)
            } catch {
                await attachments?.suspendAccount(bareJID)
                try? await runtime.removeAccount(bareJID)
                _ = try? await store.setAccountEnabled(false, for: bareJID)
                throw error
            }
        } else {
            if calls?.activeAccount == bareJID {
                await calls?.terminateActiveCall()
            }
            await disablePushRegistration(for: bareJID)
            _ = try await store.setAccountEnabled(false, for: bareJID)
            await attachments?.suspendAccount(bareJID)
            try await runtime.removeAccount(bareJID)
        }

        await publishAccountsChange()
    }

    func removeAccountLocally(_ account: AccountRecord) async throws {
        guard let store else {
            throw AccountsStoreError.missingAccount(account.bareJID.rawValue)
        }
        let runtime = try xmppRuntime()
        let applicationSupportURL = try vault.applicationSupportURL

        if calls?.activeAccount == account.bareJID {
            await calls?.terminateActiveCall()
        }
        await disablePushRegistration(for: account.bareJID)
        await attachments?.suspendAccount(account.bareJID)
        try await runtime.removeAccount(account.bareJID)
        try await store.removeAccount(account.bareJID)
        await attachments?.removeAccount(account.bareJID)
        avatars.removeAccount(account.bareJID)
        await publishAccountsChange()

        do {
            try account.removeStorage(applicationSupportURL: applicationSupportURL)
        } catch {
            logger.log(
                "[accounts]",
                .error,
                "storage cleanup failed",
                [
                    "jid": account.bareJID.rawValue,
                    "error": error.localizedDescription
                ],
                nil
            )
        }
    }

    private func publishAccountsChange() async {
        accountsRevision &+= 1
        await refreshAppState()
    }
}

// MARK: - Lifecycle
extension AppEnvironment {
    func handleScenePhase(_ phase: ScenePhase) async {
        switch phase {
        case .active:
            isForeground = true
            calls?.setForeground(true)
            await bootstrap()
            if let runtime {
                await runtime.setApplicationActive(true)
                await runtime.resumeAccounts()
            }

        case .background:
            isForeground = false
            calls?.setForeground(false)
            if let runtime {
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

    private func handleNetworkPathChange(_ change: NetworkPathChange) async {
        guard isForeground || calls?.hasLiveCall == true, let runtime else { return }
        logger.log(
            "[network]",
            .trace,
            "path changed",
            [
                "from": change.previous.description,
                "to": change.current.description
            ],
            nil
        )
        do {
            _ = try await runtime.networkChanged()
        } catch {
            logger.log(
                "[network]",
                .error,
                "network change dispatch failed",
                ["error": error.localizedDescription],
                nil
            )
        }
    }
}

// MARK: - Logs
extension AppEnvironment {
    func logChatAttachmentSend(
        owner: BareJID,
        dialog: BareJID,
        localID: String,
        event: String,
        phase: String,
        pendingCount: Int,
        applied: Bool
    ) {
        logger.log(
            "[chat]",
            .debug,
            "attachment send event",
            [
                "applied": String(applied),
                "dialog": dialog.rawValue,
                "event": event,
                "localID": localID,
                "owner": owner.rawValue,
                "pending": String(pendingCount),
                "phase": phase
            ],
            nil
        )
    }

    func logChatEncryptionInvariant(owner: BareJID, message: MessageSnapshot) {
        logger.log(
            "[chat]",
            .error,
            "not-for-this-device message contains a plaintext body",
            [
                "owner": owner.rawValue,
                "dialog": message.dialogJID.rawValue,
                "local_id": message.localID,
                "direction": String(describing: message.direction),
                "source": String(describing: message.source)
            ],
            nil
        )
    }

    func logChatError(operation: String, owner: BareJID, dialog: BareJID, error: any Error) {
        var metadata = [
            "dialog": dialog.rawValue,
            "operation": operation,
            "owner": owner.rawValue
        ]
        if let error = error as? XMPPError {
            metadata["action"] = String(error.actionType)
            metadata["category"] = String(error.category)
            metadata["code"] = String(error.code)
            metadata["operation_id"] = String(error.operationID)
            metadata["stage"] = String(error.stage)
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
