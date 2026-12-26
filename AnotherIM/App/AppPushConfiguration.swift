import Foundation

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
        isSandbox ? "anotherimIOSdev" : "anotherimIOSprod"
    }

    /// The PushKit token's module: `pushType: voip`, topic `<bundle id>.voip`,
    /// registered with `apushCalls: only`, and apushd sends it calls only.
    static var voipPushModule: String {
        isSandbox ? "anotherimIOSVoipdev" : "anotherimIOSVoipprod"
    }

    /// Whether APNs issues this build's tokens for its sandbox. That follows
    /// the `aps-environment` of the profile the app is signed with, not the
    /// build configuration: a Release build run from Xcode is signed for
    /// development, a Debug build exported Ad Hoc for production, and a token
    /// sent through the other environment's module comes back from APNs as
    /// 400 BadDeviceToken. A build with no profile (the App Store's) is
    /// production; the simulator is the sandbox.
    static let isSandbox: Bool = {
        #if targetEnvironment(simulator)
            return true
        #else
            guard let profile = try? Data(contentsOf: profileURL) else { return false }
            return apsEnvironment(profile: profile) == "development"
        #endif
    }()

    private static var profileURL: URL {
        #if targetEnvironment(macCatalyst)
            Bundle.main.bundleURL.appendingPathComponent("Contents/embedded.provisionprofile")
        #else
            Bundle.main.bundleURL.appendingPathComponent("embedded.mobileprovision")
        #endif
    }

    /// The `aps-environment` of a provisioning profile, whose plist sits
    /// unencrypted inside its CMS signature.
    static func apsEnvironment(profile: Data) -> String? {
        guard let start = profile.range(of: Data("<?xml".utf8)) else { return nil }
        guard let end = profile.range(of: Data("</plist>".utf8), in: start.lowerBound ..< profile.endIndex) else { return nil }
        let xml = profile[start.lowerBound ..< end.upperBound]
        let plist = try? PropertyListSerialization.propertyList(from: xml, options: [], format: nil) as? [String: Any]
        let entitlements = plist?["Entitlements"] as? [String: Any]
        return (entitlements?["aps-environment"] ?? entitlements?["com.apple.developer.aps-environment"]) as? String
    }

    /// A server names it in the account's disco#info when it runs a mod_apush.
    static let apushFeature = "https://ns.another.im/push/apush/0"

    /// The module of one token.
    static func module(voIP: Bool) -> String {
        voIP ? voipPushModule : pushModule
    }

    /// The publish-options of one token's `push set_target`, as mod_apush
    /// reads them: the app's own X25519 key the summary is sealed to
    /// (`apushEncryptionPublicKey`, TACKY-MIGRATION.md D7), the token's
    /// module, and on the PushKit token `apushCalls: only` -- calls and
    /// nothing else, since iOS ends an app that gets a VoIP push and reports
    /// no call. The APNs token takes messages, as a call rings through
    /// PushKit, and asks for read pushes (`apushRead: 1`): a silent
    /// background push when the chat was read on another device, on which
    /// the app withdraws the chat's notices (AppDelegate). A server that does
    /// not know the field keeps it and ignores it.
    static func registrationOptions(voIP: Bool, encryptionPublicKey: String) -> [String: String] {
        var options = [
            "apushEncryptionPublicKey": encryptionPublicKey,
            "pushModule": module(voIP: voIP)
        ]
        if voIP {
            options["apushCalls"] = "only"
        } else {
            options["apushRead"] = "1"
        }
        return options
    }

    /// What goes with the APNs token's `push set_public_target` beside the
    /// module and the tag, for a server on another domain that runs a
    /// mod_apush of its own: the envelope key and the read pushes, as above.
    /// libtacky takes these fields alone and sends them, with the mute lists
    /// (its `muteLists`, on unless declined: that server then pushes nothing
    /// for a muted chat), only where the account's server names
    /// `https://ns.another.im/push/apush/0`. `apushCalls: also`: a mod_apush
    /// that holds the key pushes nothing for a call to a registration that
    /// takes none, where a stock server's push at least said "New message".
    /// The public path has no PushKit module, so the call comes as an alert
    /// with its sealed summary: it cannot ring, and the extension shows who
    /// calls (`NotificationService.showCall`).
    static func publicOptions(encryptionPublicKey: String) -> [String: String] {
        ["apushEncryptionPublicKey": encryptionPublicKey, "apushRead": "1", "apushCalls": "also"]
    }
}
