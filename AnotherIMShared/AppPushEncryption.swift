import CryptoKit
import Foundation
import Security

/// The push envelope (anotherim-server's mod_apush, delivered by apushd as
/// `apushEncrypted`): the summary of what woke the device, sealed to the
/// X25519 key this device registered as `apushEncryptionPublicKey`.
///
///     1 || ephemeral X25519 key (32) || nonce (12) || AES-256-GCM tag (16) || ciphertext
///
/// keyed by HKDF-SHA256 of the shared secret (32 zero bytes of salt) with
/// `apush-v2` as the info and as the associated data. Version 2, which
/// libtacky's box writes (info: the label, the ephemeral key and ours), is
/// read too. The plaintext is JSON (`AppPushPayload`). The key lives in the
/// shared Keychain group, because the Notification Service Extension opens
/// the envelope without the backend (D6); its Keychain name is fpush's, as
/// the key itself did not change.
enum AppPushEncryption {
    private static let label = Data("apush-v2".utf8)
    private static let keychainAccount = "fpush-x25519-v1"
    private static let keychainService = "im.narayana.anotherim.push"
    private static let keyLock = NSLock()

    static func publicKeyBase64() throws -> String {
        keyLock.lock()
        defer { keyLock.unlock() }

        return try privateKey(createIfMissing: true)
            .publicKey
            .rawRepresentation
            .base64EncodedString()
    }

    static func publicKeyFingerprint() throws -> String {
        keyLock.lock()
        defer { keyLock.unlock() }

        let data = try privateKey(createIfMissing: false)
            .publicKey
            .rawRepresentation
        return SHA256.hash(data: data)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    static func decryptPayload(_ encodedEnvelope: String) throws -> AppPushPayload {
        guard let envelope = Data(base64Encoded: encodedEnvelope), envelope.count >= 61 else {
            throw AppPushEncryptionError.invalidEnvelope
        }
        let version = envelope[envelope.startIndex]
        guard version == 1 || version == 2 else {
            throw AppPushEncryptionError.unsupportedEnvelopeVersion
        }
        let bytes = Data(envelope)
        let ephemeralPublic = bytes.subdata(in: 1 ..< 33)
        let ephemeralKey = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: ephemeralPublic)
        let nonce = try AES.GCM.Nonce(data: bytes.subdata(in: 33 ..< 45))
        let tag = bytes.subdata(in: 45 ..< 61)
        let ciphertext = bytes.subdata(in: 61 ..< bytes.count)
        let privateKey: Curve25519.KeyAgreement.PrivateKey = try {
            keyLock.lock()
            defer { keyLock.unlock() }
            return try self.privateKey(createIfMissing: false)
        }()
        let sharedSecret = try privateKey.sharedSecretFromKeyAgreement(with: ephemeralKey)
        let info = version == 1 ? label : label + ephemeralPublic + privateKey.publicKey.rawRepresentation
        let symmetricKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(repeating: 0, count: 32),
            sharedInfo: info,
            outputByteCount: 32
        )
        let sealedBox = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        let plaintext = try AES.GCM.open(sealedBox, using: symmetricKey, authenticating: label)
        return try AppPushPayload(json: plaintext)
    }

    /// The key goes, for a store that is destroyed: a server that still holds a registration of its accounts seals
    /// to a key nobody has, and its pushes name nobody here. The next registration makes a new one.
    static func reset() {
        guard let accessGroup = AppSharedConfiguration.keychainAccessGroup else { return }
        keyLock.lock()
        defer { keyLock.unlock() }
        AppSharedKeychain.deleteData(service: keychainService, account: keychainAccount, accessGroup: accessGroup)
    }

    private static func privateKey(createIfMissing: Bool) throws -> Curve25519.KeyAgreement.PrivateKey {
        guard let accessGroup = AppSharedConfiguration.keychainAccessGroup else {
            throw AppPushEncryptionError.missingAccessGroup
        }
        if let data = try AppSharedKeychain.loadData(service: keychainService, account: keychainAccount, accessGroup: accessGroup) {
            return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: data)
        }
        guard createIfMissing else {
            throw AppPushEncryptionError.missingPrivateKey
        }

        let key = Curve25519.KeyAgreement.PrivateKey()
        try AppSharedKeychain.saveData(
            key.rawRepresentation,
            service: keychainService,
            account: keychainAccount,
            accessGroup: accessGroup,
            accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        )
        return key
    }
}

/// What a push says (mod_apush's summary, `"v": 2`): a message, a call,
/// a call over, a wake with nothing to show, or a read push (the chat was
/// read or answered on another device, so its notices are withdrawn).
/// Never a message's text.
enum AppPushPayload: Equatable {
    case summary(AppPushSummary)
    case call(AppCallPush)
    /// `kind: "callend"`: a call this device was rung for was answered or
    /// declined on another device of the account, or the caller gave up.
    case callEnd(AppCallEndPush)
    case wake
    /// `kind: "read"`, or a message summary with an explicit `count: 0`
    /// (anotherim-js docs/push.md, "Read elsewhere").
    case read(account: String, chat: String)

    /// The account the push is for, nil for a wake.
    var account: String? {
        switch self {
        case .summary(let summary): return summary.account
        case .call(let call): return call.account
        case .callEnd(let end): return end.account
        case .read(let account, _): return account
        case .wake: return nil
        }
    }

    init(json: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: json) as? [String: Any],
              let kind = object["kind"] as? String
        else {
            throw AppPushEncryptionError.invalidPayload
        }
        let account = object["account"] as? String ?? ""
        let chat = object["chat"] as? String ?? ""
        let name = (object["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        switch kind {
        case "message":
            let count = (object["count"] as? NSNumber)?.intValue ?? 1
            if count == 0, object["count"] != nil, !chat.isEmpty {
                self = .read(account: account, chat: chat)
                return
            }
            var summary = AppPushSummary(
                account: account,
                chat: chat,
                name: name,
                nick: (object["nick"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                count: min(max(count, 1), AppPushSummary.maximumCount)
            )
            summary.isMention = Self.flag(object["mention"])
            summary.isSilent = Self.flag(object["silent"])
            summary.isQuiet = Self.flag(object["quiet"])
            summary.ids = ["id", "archive_id"].compactMap { object[$0] as? String }.filter { !$0.isEmpty }
            self = .summary(summary)

        case "call":
            guard let id = object["id"] as? String, !id.isEmpty, !chat.isEmpty else {
                throw AppPushEncryptionError.invalidPayload
            }
            let media = (object["media"] as? [String] ?? []).compactMap(AppCallPush.Media.init(rawValue:))
            self = .call(AppCallPush(sender: chat, sessionID: id, media: Set(media), name: name, account: account))

        case "callend":
            guard let id = object["id"] as? String, !id.isEmpty else {
                throw AppPushEncryptionError.invalidPayload
            }
            let reason = AppCallEndPush.Reason(rawValue: object["reason"] as? String ?? "") ?? .elsewhere
            self = .callEnd(AppCallEndPush(account: account, caller: chat, sessionID: id, reason: reason))

        case "subscribe":
            // Someone asks to be a contact (anotherim-server
            // feat/r14-subscribe-push): who, and the line they sent.
            guard !chat.isEmpty else {
                throw AppPushEncryptionError.invalidPayload
            }
            var summary = AppPushSummary(account: account, chat: chat, name: name, nick: nil, count: 1)
            summary.isContactRequest = true
            summary.requestLine = (object["status"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            self = .summary(summary)

        case "wake":
            self = .wake

        case "read":
            guard !chat.isEmpty else {
                throw AppPushEncryptionError.invalidPayload
            }
            self = .read(account: account, chat: chat)

        default:
            throw AppPushEncryptionError.invalidPayload
        }
    }

    /// A summary's flag (`"mention":true`): absent, or anything but true, is false.
    private static func flag(_ value: Any?) -> Bool {
        if let bool = value as? Bool { return bool }
        return (value as? NSNumber)?.boolValue ?? false
    }
}

/// A message push: which chat, and how many came since the user last read
/// or wrote there. `chat` is the contact's bare JID, a room's, or for a
/// room's private message `room@service/nick`.
struct AppPushSummary: Equatable {
    /// the most unread a push may claim for one chat
    static let maximumCount = 99_999

    let account: String
    let chat: String
    /// The roster's name for the contact, or the room's in the bookmarks.
    let name: String?
    /// In a room, who wrote.
    let nick: String?
    let count: Int
    /// `kind: "subscribe"`: a contact request, not a message.
    var isContactRequest = false
    /// The line the request carried, "" for none.
    var requestLine = ""
    /// `"mention":true`: a room's message that mentions us, as the server
    /// could tell (never inside an encrypted message).
    var isMention = false
    /// `"silent":true`: sent quietly, or from a chat on Quiet; no sound.
    var isSilent = false
    /// `"quiet":true`: from a chat on Quiet (with `silent`).
    var isQuiet = false
    /// The message's stanza id and archive id (`id`, `archive_id`), for
    /// AppNoticeFold to tell a message the app told of already.
    var ids: [String] = []
}

/// A call push: the caller, the Jingle session it proposed, audio or video.
struct AppCallPush: Equatable {
    enum Media: String, Hashable {
        case audio
        case video
    }

    let sender: String
    let sessionID: String
    let media: Set<Media>
    /// The roster's name for the caller, when there is one.
    var name: String?
    var account = ""
}

/// A call push's end (mod_apush's call-end push): the call `sessionID` from
/// `caller` is over for this device.
struct AppCallEndPush: Equatable {
    enum Reason: String {
        /// Another device of the account answered or declined it (its
        /// `<proceed/>`, `<accept/>` or `<reject/>`), or the caller's
        /// `<finish/>` after a session elsewhere.
        case elsewhere
        /// The caller gave up (`<retract/>`): a missed call.
        case retracted
    }

    let account: String
    let caller: String
    let sessionID: String
    let reason: Reason
}

enum AppPushEncryptionError: Error {
    case invalidEnvelope
    case unsupportedEnvelopeVersion
    case missingAccessGroup
    case missingPrivateKey
    case invalidPayload
}
