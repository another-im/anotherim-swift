import CryptoKit
import Foundation
import Security

enum AppPushEncryption {
    private static let authenticatedData = Data("anotherim-fpush-encrypted-v1".utf8)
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
        guard envelope[0] == 1 else {
            throw AppPushEncryptionError.unsupportedEnvelopeVersion
        }

        let ephemeralKey = try Curve25519.KeyAgreement.PublicKey(
            rawRepresentation: envelope.subdata(in: 1 ..< 33)
        )
        let nonce = try AES.GCM.Nonce(data: envelope.subdata(in: 33 ..< 45))
        let tag = envelope.subdata(in: 45 ..< 61)
        let ciphertext = envelope.subdata(in: 61 ..< envelope.count)
        let sharedSecret = try privateKey(createIfMissing: false)
            .sharedSecretFromKeyAgreement(with: ephemeralKey)
        let symmetricKey = sharedSecret.hkdfDerivedSymmetricKey(
            using: SHA256.self,
            salt: Data(repeating: 0, count: 32),
            sharedInfo: authenticatedData,
            outputByteCount: 32
        )
        let sealedBox = try AES.GCM.SealedBox(
            nonce: nonce,
            ciphertext: ciphertext,
            tag: tag
        )
        let plaintext = try AES.GCM.open(
            sealedBox,
            using: symmetricKey,
            authenticating: authenticatedData
        )
        return try AppPushPayload(xml: plaintext)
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

enum AppPushPayload {
    case summary(AppPushSummary)
    case call(AppCallPush)

    init(xml: Data) throws {
        let delegate = AppPushPayloadParser()
        let parser = XMLParser(data: xml)
        parser.shouldProcessNamespaces = true
        parser.delegate = delegate
        guard parser.parse() else {
            throw AppPushEncryptionError.invalidPayload
        }
        self = try delegate.payload()
    }
}

/// The XEP-0357 summary mod_another_fpush seals for one device: the
/// sender's bare JID (`last-message-sender`, a room's JID for a group
/// chat), how many messages from that sender were pushed to this device
/// since it last had a live session (`message-count`), and what woke it
/// (`kind`: `message` or `call`). The server never sends message text
/// (the user: "plaintext messages will be never included in the pushes");
/// a `last-message-body` from an older server is not read at all.
struct AppPushSummary {
    enum Kind: Equatable {
        case message
        case call
    }

    let fields: [String: String]

    var sender: String? {
        guard let value = fields["last-message-sender"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty
        else { return nil }
        return value
    }

    /// The pending count from that sender; an older server sent none, and
    /// a push is at least one message.
    var count: Int {
        guard let value = fields["message-count"].flatMap({ Int($0.trimmingCharacters(in: .whitespaces)) }),
              value > 0
        else { return 1 }
        return value
    }

    var kind: Kind {
        fields["kind"] == "call" ? .call : .message
    }
}

/// What a sealed push's notice says, built from the sender and the count
/// only, never from a body (the web app's `push/notice.ts` and the Android
/// and desktop shells word it the same). English: the extension carries
/// none of the app's string catalog, and the system shows the app's own
/// notice, in the user's language, once the app has the message itself.
enum AppPushNotice {
    static func text(for summary: AppPushSummary) -> (title: String, body: String) {
        let who = displayName(summary.sender ?? "")
        switch summary.kind {
        case .call:
            return (who.isEmpty ? "Incoming call" : "Call from \(who)", "Open another.im to answer.")
        case .message:
            return (who.isEmpty ? "another.im" : who, newMessages(summary.count))
        }
    }

    /// "1 new message", "N new messages".
    static func newMessages(_ count: Int) -> String {
        count == 1 ? "1 new message" : "\(count) new messages"
    }

    /// The JID's local part (the extension knows no roster names), the
    /// whole bare JID for a JID without one.
    static func displayName(_ jid: String) -> String {
        let bare = jid.split(separator: "/", maxSplits: 1).first.map(String.init) ?? jid
        guard let at = bare.firstIndex(of: "@") else { return bare }
        let local = String(bare[..<at])
        return local.isEmpty ? bare : local
    }
}

struct AppCallPush: Equatable {
    enum Media: String, Hashable {
        case audio
        case video
    }

    let sender: String
    let sessionID: String
    let media: Set<Media>
}

enum AppPushEncryptionError: Error {
    case invalidEnvelope
    case unsupportedEnvelopeVersion
    case missingAccessGroup
    case missingPrivateKey
    case invalidPayload
}

private final class AppPushPayloadParser: NSObject, XMLParserDelegate {
    private enum Kind {
        case summary
        case call
    }

    private static let callNamespace = "urn:xmpp:call-push:0"
    private static let dataFormNamespace = "jabber:x:data"
    private static let summaryFormType = "urn:xmpp:push:summary"

    private var kind: Kind?
    private var depth = 0
    private var fields: [String: String] = [:]
    private var currentField: String?
    private var currentValue = ""
    private var readingValue = false
    private var callID: String?
    private var callSender: String?
    private var callMedia: Set<AppCallPush.Media> = []

    func payload() throws -> AppPushPayload {
        switch kind {
        case .summary:
            guard fields["FORM_TYPE"] == Self.summaryFormType else {
                throw AppPushEncryptionError.invalidPayload
            }
            return .summary(AppPushSummary(fields: fields))

        case .call:
            guard
                let callID,
                !callID.isEmpty,
                let callSender,
                !callSender.isEmpty
            else {
                throw AppPushEncryptionError.invalidPayload
            }
            return .call(
                AppCallPush(
                    sender: callSender,
                    sessionID: callID,
                    media: callMedia
                )
            )

        case nil:
            throw AppPushEncryptionError.invalidPayload
        }
    }

    func parser(
        _: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName _: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        if depth == 0 {
            if elementName == "x", namespaceURI == Self.dataFormNamespace {
                kind = .summary
            } else if elementName == "call", namespaceURI == Self.callNamespace {
                kind = .call
                callID = attributeDict["id"]
                callSender = attributeDict["from"]
            }
        } else if kind == .summary {
            if depth == 1, elementName == "field", namespaceURI == Self.dataFormNamespace {
                currentField = attributeDict["var"]
            } else if depth == 2, elementName == "value", namespaceURI == Self.dataFormNamespace, currentField != nil {
                currentValue = ""
                readingValue = true
            }
        } else if
            kind == .call,
            depth == 1,
            elementName == "media",
            namespaceURI == Self.callNamespace,
            let value = attributeDict["type"],
            let media = AppCallPush.Media(rawValue: value)
        {
            callMedia.insert(media)
        }
        depth += 1
    }

    func parser(_: XMLParser, foundCharacters string: String) {
        if readingValue {
            currentValue += string
        }
    }

    func parser(_: XMLParser, foundCDATA data: Data) {
        if readingValue, let string = String(data: data, encoding: .utf8) {
            currentValue += string
        }
    }

    func parser(
        _: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName _: String?
    ) {
        depth -= 1
        if
            kind == .summary,
            depth == 2,
            elementName == "value",
            namespaceURI == Self.dataFormNamespace,
            let currentField
        {
            fields[currentField] = currentValue
            readingValue = false
        } else if
            kind == .summary,
            depth == 1,
            elementName == "field",
            namespaceURI == Self.dataFormNamespace
        {
            currentField = nil
        }
    }
}
