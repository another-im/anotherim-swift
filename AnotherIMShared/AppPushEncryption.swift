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

    static func decryptSummary(_ encodedEnvelope: String) throws -> AppPushSummary {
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
        return try AppPushSummary(xml: plaintext)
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

struct AppPushSummary {
    let fields: [String: String]

    var sender: String? {
        fields["last-message-sender"]
    }

    var body: String? {
        fields["last-message-body"]
    }

    init(xml: Data) throws {
        let delegate = AppPushSummaryParser()
        let parser = XMLParser(data: xml)
        parser.delegate = delegate
        guard parser.parse() else {
            throw AppPushEncryptionError.invalidSummary
        }
        fields = delegate.fields
    }
}

struct AppVoIPPushSummary: Equatable {
    enum Media: String {
        case audio
        case video
    }

    let sender: String
    let proposeID: String
    let media: Media

    init?(summary: AppPushSummary) {
        guard
            let sender = summary.fields["sender"],
            !sender.isEmpty,
            let proposeID = summary.fields["propose-id"],
            !proposeID.isEmpty,
            let mediaValue = summary.fields["media"],
            let media = Media(rawValue: mediaValue)
        else { return nil }

        self.sender = sender
        self.proposeID = proposeID
        self.media = media
    }
}

enum AppPushEncryptionError: Error {
    case invalidEnvelope
    case unsupportedEnvelopeVersion
    case missingAccessGroup
    case missingPrivateKey
    case invalidSummary
}

private final class AppPushSummaryParser: NSObject, XMLParserDelegate {
    var fields: [String: String] = [:]

    private var currentField: String?
    private var currentValue = ""
    private var readingValue = false

    func parser(_: XMLParser, didStartElement elementName: String, namespaceURI _: String?, qualifiedName _: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "field" {
            currentField = attributeDict["var"]
        } else if elementName == "value", currentField != nil {
            currentValue = ""
            readingValue = true
        }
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

    func parser(_: XMLParser, didEndElement elementName: String, namespaceURI _: String?, qualifiedName _: String?) {
        if elementName == "value", let currentField {
            fields[currentField] = currentValue
            readingValue = false
        } else if elementName == "field" {
            currentField = nil
        }
    }
}
