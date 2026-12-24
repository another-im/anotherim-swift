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

    /// the contact's devices a secret chat can be asked of: those that announce OTR, else those whose client is not
    /// known yet, or all once the contact wrote with OTR's tag. empty with some online: none can
    static func devices(_ resources: [String: TackyPresence], tagged: Bool) -> [ContactDevice] {
        let online = resources.filter(\.value.isOnline)
        var able = online.filter { $0.value.features.contains("urn:xmpp:otr:0") }
        if able.isEmpty { able = online.filter { tagged || $0.value.features.isEmpty } }
        return able.map { ContactDevice(resource: $0.key, presence: $0.value) }.sorted(by: ContactDevice.byUse)
    }

    /// a reply as words: the first lines of what it answers quoted over it, without that one's own quotes
    static func reply(_ words: String, to answered: String) -> String {
        let quote = answered.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix(">") }.prefix(3).map { "> \($0.prefix(200))" }
        return (quote + [words]).joined(separator: "\n")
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
