/// Where the app's push tokens are registered: the account's own App Server,
/// apushd (found per account, `serviceJID(in:account:)`), and for each token
/// the apushd module that delivers it (anotherim-server's push/settings.sh
/// names the four). A module has one APNs topic and one delivery class, so
/// the APNs token (an `alert` push to the app's bundle id) and the PushKit
/// token (a `voip` push to `<bundle id>.voip`) cannot share one. Both exist
/// in dev and prod, one pair per APNs environment (README, "Push").
///
/// The two platforms differ (`Platform`): on iOS a call rings through
/// PushKit and CallKit, so the APNs token takes messages and the PushKit one
/// calls only; the Mac (Catalyst) has no PushKit and no CallKit, so its one
/// APNs token takes both (`apushCalls: also`) and the notification service
/// extension shows a call as a notice.
enum AppPushConfiguration {
    /// The address every target went to before the service was looked up
    /// per account (f74f670): a target still declared there from an older
    /// build is withdrawn once the account's own service is known.
    static let legacyServiceJID = "push.another.im"

    /// apushd's disco#info (apushd appserver/disco.go): identity
    /// `pubsub/push`, feature `urn:xmpp:push:0`.
    static let pushFeature = "urn:xmpp:push:0"

    enum Platform: String, Sendable {
        /// iPhone and iPad: APNs for messages, PushKit for calls.
        case iOS
        /// Mac Catalyst: APNs alone, messages and calls.
        case macCatalyst

        static var current: Platform {
            #if targetEnvironment(macCatalyst)
                .macCatalyst
            #else
                .iOS
            #endif
        }

        /// Whether this platform registers a PushKit (VoIP) token at all.
        var usesVoIPPush: Bool { self == .iOS }

        /// For the diagnostics: which way each kind of push comes.
        var pathDescription: String {
            switch self {
            case .iOS:
                "iOS: APNs alert (messages, wake) + PushKit VoIP (calls, CallKit)"

            case .macCatalyst:
                "Mac Catalyst: APNs alert (messages, calls as notices, wake); no PushKit"
            }
        }
    }

    /// One token's registration: its node (the hex token) and its module.
    struct Registration: Equatable, Sendable {
        let node: String
        let isVoIP: Bool
        let options: [String: String]

        var module: String { options["pushModule"] ?? "" }
    }

    // MARK: - The service

    /// The account's apushd among the services its server's disco walk found
    /// (`search services`): one that says `urn:xmpp:push:0`, or failing that
    /// one whose identity is `pubsub/push`; of several, the one at
    /// `push.<domain>` (push/settings.sh's address) first. With none found
    /// -- a walk not finished, or a server that lists no items -- the
    /// address push/settings.sh gives apushd, `push.<account domain>`.
    static func serviceJID(in services: [TackyService], account: BareJID) -> String {
        foundServiceJID(in: services, account: account) ?? fallbackServiceJID(account: account)
    }

    /// The push service the walk found, nil when it found none.
    static func foundServiceJID(in services: [TackyService], account: BareJID) -> String? {
        let preferred = fallbackServiceJID(account: account)
        let byFeature = services.filter { $0.features.contains(pushFeature) }
        let byIdentity = services.filter(isPushIdentity)
        for candidates in [byFeature, byIdentity] where !candidates.isEmpty {
            if let match = candidates.first(where: { $0.jid.lowercased() == preferred }) {
                return match.jid.lowercased()
            }
            return candidates[0].jid.lowercased()
        }
        return nil
    }

    static func fallbackServiceJID(account: BareJID) -> String {
        "push.\(account.domain.lowercased())"
    }

    private static func isPushIdentity(_ service: TackyService) -> Bool {
        (service.category == "pubsub" && service.type == "push")
            || service.identities.contains { $0.category == "pubsub" && $0.type == "push" }
    }

    // MARK: - The modules

    /// The APNs token's module: `pushType: alert`, topic the app's bundle id
    /// (the Catalyst build's bundle id is the same, so the same module).
    static var pushModule: String {
        #if DEBUG
            "anotherimIOSdev"
        #else
            "anotherimIOSprod"
        #endif
    }

    /// The PushKit token's module: `pushType: voip`, topic `<bundle id>.voip`,
    /// registered with `apushCalls: only`, and apushd sends it calls only.
    static var voipPushModule: String {
        #if DEBUG
            "anotherimIOSVoipdev"
        #else
            "anotherimIOSVoipprod"
        #endif
    }

    /// The module of one token.
    static func module(voIP: Bool) -> String {
        voIP ? voipPushModule : pushModule
    }

    // MARK: - The options

    /// The publish-options of one token's `push set_target`, as mod_apush
    /// reads them: the app's own X25519 key the summary is sealed to
    /// (`apushEncryptionPublicKey`, TACKY-MIGRATION.md D7), the token's
    /// module, and `apushCalls`:
    ///
    /// - iOS, PushKit token: `only` -- calls and nothing else, since iOS
    ///   ends an app that gets a VoIP push and reports no call.
    /// - iOS, APNs token: none -- messages (and wakes) only, as a call rings
    ///   through PushKit.
    /// - Mac, APNs token: `also` -- messages and calls, as mod_apush gives a
    ///   Web Push registration; the alert module sends a call as an alert.
    static func registrationOptions(
        voIP: Bool,
        encryptionPublicKey: String,
        platform: Platform = .current
    ) -> [String: String] {
        var options = [
            "apushEncryptionPublicKey": encryptionPublicKey,
            "pushModule": module(voIP: voIP)
        ]
        if voIP {
            options["apushCalls"] = "only"
        } else if platform == .macCatalyst {
            options["apushCalls"] = "also"
        }
        return options
    }

    /// Every target this device wants for an account, from the tokens it
    /// has: on the Mac the APNs one alone, whatever PushKit may have said.
    static func registrations(
        apnsToken: String?,
        voIPToken: String?,
        encryptionPublicKey: String,
        platform: Platform = .current
    ) -> [Registration] {
        var registrations: [Registration] = []
        if let apnsToken, !apnsToken.isEmpty {
            registrations.append(Registration(
                node: apnsToken,
                isVoIP: false,
                options: registrationOptions(voIP: false, encryptionPublicKey: encryptionPublicKey, platform: platform)
            ))
        }
        if platform.usesVoIPPush, let voIPToken, !voIPToken.isEmpty {
            registrations.append(Registration(
                node: voIPToken,
                isVoIP: true,
                options: registrationOptions(voIP: true, encryptionPublicKey: encryptionPublicKey, platform: platform)
            ))
        }
        return registrations
    }
}
