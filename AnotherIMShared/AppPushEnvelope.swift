import Foundation

/// Which pushes' sealed summaries are believed. The app has one APNs token
/// and one envelope key for all its accounts, and more than one server may
/// hold both, so any of them could seal a summary that names another account.
///
/// A push from our own servers carries no `apushTag`. One that does came
/// over apushd's public path, from a server that registered the token there
/// (apushd PROTOCOL-register-0.md). A tag this app made (`AppPushTags`) names
/// its account, and a summary beside it is believed for that account alone;
/// one it did not make names nobody, and the push is treated as one with no
/// envelope (anotherim-js `push_notice.rs` `push_account`, the same rule).
enum AppPushEnvelope {
    /// The push's envelope to open, nil when it has none or none to believe.
    static func sealed(in payload: [AnyHashable: Any], tags: AppPushTags) -> String? {
        if isTagged(payload), account(of: payload, tags: tags) == nil { return nil }
        return payload["apushEncrypted"] as? String
    }

    /// The account a push's tag names, nil with no tag or an unknown one.
    static func account(of payload: [AnyHashable: Any], tags: AppPushTags) -> String? {
        (payload["apushTag"] as? String).flatMap(tags.account(tag:))
    }

    /// Whether a summary may name `account` in a push whose tag is `tagged`'s.
    static func believes(account: String, tagged: String?) -> Bool {
        guard let tagged else { return true }
        return account.lowercased() == tagged.lowercased()
    }

    /// Whether a push has a tag that names no account here: one turned off
    /// or removed that its server still pushes for, or a tag made elsewhere.
    static func namesNobody(_ payload: [AnyHashable: Any], tags: AppPushTags) -> Bool {
        isTagged(payload) && account(of: payload, tags: tags) == nil
    }

    private static func isTagged(_ payload: [AnyHashable: Any]) -> Bool {
        guard let tag = payload["apushTag"] else { return false }
        return (tag as? String)?.isEmpty != true
    }
}
