import CryptoKit
import Foundation

/// XEP-0454, OMEMO media sharing, in CryptoKit.
///
/// An encrypted share is an ordinary HTTPS upload of AES-256-GCM
/// ciphertext with the 16-byte tag appended, and the key and IV ride in
/// the fragment of an `aesgcm://` URL -- a fragment is never sent to a
/// server, and the URL itself rides inside the OMEMO body. The wire form is
/// `another-tacky/lib/taco/modules/file.tcl`'s (`aesgcm_url`,
/// `aesgcm_parse`), the same one `anotherim-web/ui/src/protocol/media.ts`
/// speaks:
///
///     aesgcm://host/path/pic.png#<hex iv><hex key>
///
/// The **key is always the trailing 32 bytes**; what is left in front is the
/// IV, 12 bytes from every current client and 16 from some older ones, so
/// a fragment is parsed from the back.
enum AttachmentCipher {
    enum CipherError: Error, LocalizedError, Equatable {
        case notAnEncryptedShare
        case badFragment
        case unsupportedNonce
        case authenticationFailed

        var errorDescription: String? {
            switch self {
            case .notAnEncryptedShare: "Not an encrypted share."
            case .badFragment: "The share's key is unreadable."
            case .unsupportedNonce: "The share uses an unsupported nonce size."
            case .authenticationFailed: "The file did not decrypt: it was altered or the key is wrong."
            }
        }
    }

    /// The `https://` URL and the secret behind an `aesgcm://` one; `nil`
    /// when it is not one, or is one with nothing usable in its fragment
    /// (a sender we cannot read, not a reason to throw).
    static func parse(_ url: String) -> (httpsURL: URL, secret: AttachmentShareSecret)? {
        guard url.lowercased().hasPrefix("aesgcm://") else { return nil }
        let rest = url.dropFirst("aesgcm://".count)
        guard let hash = rest.firstIndex(of: "#") else { return nil }
        let address = rest[..<hash]
        let fragment = String(rest[rest.index(after: hash)...])
        guard
            !fragment.isEmpty,
            fragment.allSatisfy(\.isHexDigit),
            fragment.count > AttachmentShareSecret.keyByteCount * 2,
            fragment.count.isMultiple(of: 2)
        else {
            return nil
        }
        let ivHexCount = fragment.count - AttachmentShareSecret.keyByteCount * 2
        let ivHex = String(fragment.prefix(ivHexCount))
        let keyHex = String(fragment.suffix(AttachmentShareSecret.keyByteCount * 2))
        guard let iv = Data(hexString: ivHex), let key = Data(hexString: keyHex) else { return nil }
        guard let httpsURL = URL(string: "https://" + address), httpsURL.host?.isEmpty == false else { return nil }
        return (httpsURL, AttachmentShareSecret(iv: iv, key: key))
    }

    /// The `aesgcm://` form of an `https://` URL with the secret in its fragment.
    static func shareURL(getURL: String, secret: AttachmentShareSecret) -> String {
        let bare: String
        if let range = getURL.range(of: "://") {
            bare = String(getURL[range.upperBound...])
        } else {
            bare = getURL
        }
        return "aesgcm://" + bare + "#" + secret.iv.lowerHexString + secret.key.lowerHexString
    }

    /// A fresh 12-byte IV and 32-byte key.
    static func makeSecret() throws -> AttachmentShareSecret {
        AttachmentShareSecret(
            iv: try Data.randomBytes(count: AttachmentShareSecret.ivByteCount),
            key: try Data.randomBytes(count: AttachmentShareSecret.keyByteCount)
        )
    }

    /// The two parts of what goes up, the tag last.
    static func seal(_ plaintext: Data, secret: AttachmentShareSecret) throws -> (ciphertext: Data, tag: Data) {
        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: secret.iv)
        } catch {
            throw CipherError.unsupportedNonce
        }
        let box = try AES.GCM.seal(plaintext, using: SymmetricKey(data: secret.key), nonce: nonce)
        return (box.ciphertext, box.tag)
    }

    /// The plaintext behind `ciphertext + tag`; throws when the tag does not check out.
    static func open(_ bytes: Data, secret: AttachmentShareSecret) throws -> Data {
        guard bytes.count >= AttachmentShareSecret.tagByteCount else { throw CipherError.authenticationFailed }
        guard secret.key.count == AttachmentShareSecret.keyByteCount else { throw CipherError.badFragment }
        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: secret.iv)
        } catch {
            throw CipherError.unsupportedNonce
        }
        let ciphertext = bytes.dropLast(AttachmentShareSecret.tagByteCount)
        let tag = bytes.suffix(AttachmentShareSecret.tagByteCount)
        let box: AES.GCM.SealedBox
        do {
            box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag)
        } catch {
            throw CipherError.badFragment
        }
        do {
            return try AES.GCM.open(box, using: SymmetricKey(data: secret.key))
        } catch {
            throw CipherError.authenticationFailed
        }
    }
}

private extension Data {
    init?(hexString: String) {
        guard hexString.count.isMultiple(of: 2) else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(hexString.count / 2)
        var index = hexString.startIndex
        while index < hexString.endIndex {
            let next = hexString.index(index, offsetBy: 2)
            guard let byte = UInt8(hexString[index ..< next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
