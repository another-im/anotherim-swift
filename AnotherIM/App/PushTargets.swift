import Foundation

/// This device's two push tokens (APNs, PushKit) and their targets on each account's server: declared to
/// the backend's push module, which keeps them and sends them again on every fresh session.
@MainActor
final class PushTargets {
    private(set) var regularToken: String?
    private(set) var voIPToken: String?
    private let logger: AppLogger
    private let backend: () -> XMPPRuntime?
    private let isStoreOpen: () -> Bool
    private let enabledAccounts: () -> [BareJID]

    init(
        logger: AppLogger,
        backend: @escaping () -> XMPPRuntime?,
        isStoreOpen: @escaping () -> Bool,
        enabledAccounts: @escaping () -> [BareJID]
    ) {
        self.logger = logger
        self.backend = backend
        self.isStoreOpen = isStoreOpen
        self.enabledAccounts = enabledAccounts
    }

    func setRegular(_ token: Data) async {
        let hex = token.lowerHexString
        guard hex != regularToken else { return }
        logger.log("[push]", .trace, "APNs token changed", ["token": hex])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.regular)
        #endif
        regularToken = hex
        await sync()
    }

    func setVoIP(_ token: Data) async {
        let hex = token.lowerHexString
        guard hex != voIPToken else { return }
        logger.log("[push]", .trace, "VoIP token changed", ["token": hex])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        voIPToken = hex
        await sync()
    }

    func invalidateVoIP() async {
        guard let voIPToken else { return }
        logger.log("[push]", .warn, "VoIP token invalidated", ["token": voIPToken])
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
        self.voIPToken = nil
        await remove(voIPToken)
    }

    /// Every enabled account's targets declared again, and a replaced token's taken off.
    func sync() async {
        guard backend() != nil, isStoreOpen() else {
            logger.log("[push]", .trace, "push sync skipped: store not open")
            return
        }
        await removeReplaced(current: regularToken, key: "push.declaredToken.regular")
        await removeReplaced(current: voIPToken, key: "push.declaredToken.voIP")
        for account in enabledAccounts() {
            await declare(for: account)
        }
    }

    /// The account's targets taken off its server: it is turned off or removed here.
    func disable(for account: BareJID) async {
        guard let runtime = backend() else { return }
        for node in [regularToken, voIPToken].compactMap({ $0 }) {
            await runtime.api.pushRemoveTarget(account.rawValue, serviceJID: AppPushConfiguration.serviceJID, node: node)
        }
        #if DEBUG
            AppPushDiagnosticsStore.clearRegistration(.regular)
            AppPushDiagnosticsStore.clearRegistration(.voIP)
        #endif
    }

    private func remove(_ node: String) async {
        guard let runtime = backend(), isStoreOpen() else { return }
        for account in enabledAccounts() {
            await runtime.api.pushRemoveTarget(account.rawValue, serviceJID: AppPushConfiguration.serviceJID, node: node)
        }
    }

    /// Removes the target of the token declared before this one, in this launch or an earlier one (iOS
    /// issued a new token, or this build was installed over one signed for the other APNs environment).
    /// libtacky keeps a declared target and enables it again on every fresh session, so a dead one stays
    /// registered: APNs answers it BadDeviceToken and the server drops the registration. A token declared
    /// by a build without this is not known here; deleting the app clears it.
    private func removeReplaced(current: String?, key: String) async {
        guard let current else { return }
        let defaults = UserDefaults.standard
        if let previous = defaults.string(forKey: key), previous != current {
            logger.log("[push]", .trace, "replaced push token removed", ["token": previous])
            await remove(previous)
        }
        defaults.set(current, forKey: key)
    }

    /// Declare both targets (APNs, PushKit) to the backend's push module, which persists the intent and
    /// re-sends them together on every fresh session so the server correlates them (push.tcl, D7: the
    /// app's own X25519 key rides along and the extension keeps decrypting). Each target names its own
    /// apushd module (`AppPushConfiguration`): the PushKit token can only be delivered through a `voip`
    /// module, and mod_apush sends it calls only (`apushCalls: only`).
    func declare(for account: BareJID) async {
        guard let runtime = backend() else { return }
        var registrations: [(token: String, isVoIP: Bool)] = []
        if let regularToken {
            registrations.append((regularToken, false))
        }
        if let voIPToken {
            registrations.append((voIPToken, true))
        }
        guard !registrations.isEmpty else { return }

        let publicKey: String
        do {
            publicKey = try AppPushEncryption.publicKeyBase64()
        } catch {
            logger.log("[push]", .error, "push registration key failed", ["jid": account.rawValue, "error": error.localizedDescription])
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
            #if DEBUG
                AppPushDiagnosticsStore.recordRegistration(registration.isVoIP ? .voIP : .regular, account: account.rawValue, success: true)
            #endif
            logger.log(
                "[push]",
                .trace,
                "push target declared",
                [
                    "call_push": registration.isVoIP ? "exclusive" : "<none>",
                    "jid": account.rawValue,
                    "push_module": AppPushConfiguration.module(voIP: registration.isVoIP),
                    "token": registration.token
                ]
            )
        }
    }
}
