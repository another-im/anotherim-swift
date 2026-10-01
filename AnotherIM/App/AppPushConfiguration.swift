/// Where the app's two push tokens are registered: the fpush service
/// (`serviceJID`) and, for each token, the fpush module that delivers it. A
/// module has one APNs topic and one delivery class, so the APNs token (an
/// `alert` push to the app's bundle id) and the PushKit token (a `voip` push
/// to `<bundle id>.voip`) cannot share one; and ejabberd's mod_fpush routes
/// a call to a registration by its module's name (`voip_push_modules`), not
/// by the `call-push` publish-option. Both modules exist in dev and prod,
/// one pair per APNs environment (README, "Push").
enum AppPushConfiguration {
    static let serviceJID = "push.another.im"

    /// The APNs token's module: `pushType: alert`, topic the app's bundle id.
    static var pushModule: String {
        #if DEBUG
            "anotherimIOSdev"
        #else
            "anotherimIOSprod"
        #endif
    }

    /// The PushKit token's module: `pushType: voip`, topic `<bundle id>.voip`,
    /// listed in mod_fpush's `voip_push_modules` so only calls reach it.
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

    /// The publish-options of one token's `push set_target`: the app's own
    /// X25519 key (TACKY-MIGRATION.md D7), the token's module, and on the
    /// PushKit token `call-push: exclusive`, which a server implementing
    /// urn:xmpp:call-push:0 reads as "calls only" (mod_fpush reads the module
    /// name instead; the option is harmless there).
    static func registrationOptions(voIP: Bool, encryptionPublicKey: String) -> [String: String] {
        var options = [
            "fpushEncryptionPublicKey": encryptionPublicKey,
            "pushModule": module(voIP: voIP)
        ]
        if voIP {
            options["call-push"] = "exclusive"
        }
        return options
    }
}
