/// Where the app's two push tokens are registered: the App Server, apushd
/// (`serviceJID`), and for each token the apushd module that delivers it
/// (anotherim-server's push/settings.sh names the four). A module has one
/// APNs topic and one delivery class, so the APNs token (an `alert` push to
/// the app's bundle id) and the PushKit token (a `voip` push to
/// `<bundle id>.voip`) cannot share one. Both exist in dev and prod, one pair
/// per APNs environment (README, "Push").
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

    /// The publish-options of one token's `push set_target`, as mod_apush
    /// reads them: the app's own X25519 key the summary is sealed to
    /// (`apushEncryptionPublicKey`, TACKY-MIGRATION.md D7), the token's
    /// module, and on the PushKit token `apushCalls: only` -- calls and
    /// nothing else, since iOS ends an app that gets a VoIP push and reports
    /// no call. The APNs token has none: messages only, as a call rings
    /// through PushKit.
    static func registrationOptions(voIP: Bool, encryptionPublicKey: String) -> [String: String] {
        var options = [
            "apushEncryptionPublicKey": encryptionPublicKey,
            "pushModule": module(voIP: voIP)
        ]
        if voIP {
            options["apushCalls"] = "only"
        }
        return options
    }
}
