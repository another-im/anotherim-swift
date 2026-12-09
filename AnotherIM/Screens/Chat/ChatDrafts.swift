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

/// Where a chat's draft is kept (anotherim-js state/draft-sync.ts): the account's sync store, the key
/// `draft/<chat>` with `{"text": ...}`, `<chat>` the chat list's own key; a secret chat's in this
/// installation's setting `secret_drafts`.
@MainActor
enum ChatDrafts {
    static let prefix = "draft/"
    static let secretSetting = "secret_drafts"

    static func key(_ jid: String) -> String {
        prefix + jid
    }

    /// a stored draft's words; empty for none or an unreadable one
    static func words(_ stored: SyncValue?) -> String {
        guard let stored, let value = try? JSONValue.parse(stored.value) else { return "" }
        return value["text"].string ?? ""
    }

    /// a secret chat's draft as this device keeps it
    static func secretWords(api: TackyAPI, owner: BareJID, jid: String) async -> String {
        guard let raw = try? await api.settingGet(secretSetting) else { return "" }
        return SecretChat.map(raw)[SecretChat.key(owner.rawValue, jid)]?.string ?? ""
    }

    /// Keep the chat's draft; empty words delete it. `false` when it was not taken, for the caller to
    /// write it again at its next quiet moment.
    static func write(_ text: String, owner: BareJID, jid: String, secret: Bool, sync: SyncStore, api: TackyAPI?) async -> Bool {
        guard secret else {
            if text.isEmpty, sync.value(owner, key(jid)) == nil { return true }
            let value = text.isEmpty ? nil : JSONValue.object(["text": .string(text)]).serialized()
            return (try? await sync.set(owner, key(jid), value)) != nil
        }
        guard let api, let raw = try? await api.settingGet(secretSetting) else { return false }
        var map = SecretChat.map(raw)
        let chat = SecretChat.key(owner.rawValue, jid)
        guard (map[chat]?.string ?? "") != text else { return true }
        map[chat] = text.isEmpty ? nil : .string(text)
        await api.settingSet(secretSetting, value: map.isEmpty ? "" : JSONValue.object(map).serialized())
        await dropStored(owner: owner, jid: jid, sync: sync)
        return true
    }

    /// a secret chat's draft found in the store goes: it would come back at every start and sit on
    /// the account's other devices
    static func dropStored(owner: BareJID, jid: String, sync: SyncStore) async {
        guard sync.value(owner, key(jid)) != nil else { return }
        try? await sync.set(owner, key(jid), nil)
    }
}
