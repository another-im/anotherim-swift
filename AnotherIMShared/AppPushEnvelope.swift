import Foundation

/// Which pushes' sealed summaries are believed. The app has one APNs token
/// and one envelope key for all its accounts, and every account's server is
/// given both, so any of them can seal a summary that names another account.
///
/// A push from our own servers carries no `apushTag`. One that does came
/// over apushd's public path, from a server that registered the token there
/// itself (apushd PROTOCOL-register-0.md), under a tag of its own making:
/// this app registers no such target, so it knows no tag, and a tag it does
/// not know names no account (anotherim-js `push_notice.rs` `push_account`,
/// the same rule). Such a push is treated as one with no envelope. Should
/// the app register public targets, the tags it made are looked up here, and
/// a summary is believed only for its own tag's account.
enum AppPushEnvelope {
    /// The push's envelope to open, nil when it has none or none to believe.
    static func sealed(in payload: [AnyHashable: Any]) -> String? {
        if let tag = payload["apushTag"], (tag as? String)?.isEmpty != true { return nil }
        return payload["apushEncrypted"] as? String
    }
}
