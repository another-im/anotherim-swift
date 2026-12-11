import Foundation

/// A secret chat (OTR, a Telegram secret chat) keeps its draft and its pins on this device, never in
/// the sync store every device of the account reads (anotherim-js state/secret-chat.ts).
enum SecretChat {
    /// libtacky's mtproto/1 `<peer>+e2e-<chat>@<gateway>`, or the shape before it, `<peer>@<gateway>/e2e-<chat>`
    static func isTelegram(_ jid: String) -> Bool {
        jid.range(of: #"^[^@/]*\+e2e-[-\d]+@[^/]+$"#, options: .regularExpression) != nil
            || jid.range(of: #"^[^/]+/e2e-[-\d]+$"#, options: .regularExpression) != nil
    }

    /// a Telegram one by its address; an OTR one, a full JID as a room's private chat is, by its row's kind
    static func isSecret(jid: String, kind: String?) -> Bool {
        if isTelegram(jid) { return true }
        return jid.contains("/") && (kind == "secret" || kind == "mtproto")
    }

    /// a chat's key in the settings that hold the secret chats' drafts and pins
    static func key(_ acc: String, _ jid: String) -> String {
        "\(acc)\u{1F}\(jid)"
    }

    /// such a setting's value, JSON `{"acc\u{1F}jid": ...}`; empty for none or an unreadable one
    static func map(_ raw: String) -> [String: JSONValue] {
        (try? JSONValue.parse(raw))?.object ?? [:]
    }
}
