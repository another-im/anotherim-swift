import another_xmpp
import Foundation

enum AppNotificationConfig {
    static let serviceJidRawValue = "push.another.im"
    static let tokenKey = "push.regularApnsTokenHex"

    static var pushModule: String {
        #if DEBUG
            "anotherimIOSdev"
        #else
            "anotherimIOSprod"
        #endif
    }

    static func pushRegistration(tokenHex: String) -> PushRegistration? {
        guard !tokenHex.isEmpty else { return nil }
        guard let serviceJid = try? BareJID(serviceJidRawValue) else { return nil }

        return try? PushRegistration(
            serviceJid: serviceJid,
            node: tokenHex,
            publishOptions: ["pushModule": [pushModule]]
        )
    }
}
