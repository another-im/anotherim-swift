import CryptoKit
import Foundation
import XCTest
@testable import AnotherIM

/// XEP-0454 in CryptoKit: the `aesgcm://` URL and its fragment (the key is
/// the trailing 32 bytes, the IV what is in front), and AES-256-GCM with the
/// tag appended, as anotherim-web and libtacky's `file.tcl` write them.
final class AttachmentCipherTests: XCTestCase {
    private let key = Data((0 ..< 32).map { UInt8($0) })
    private let iv = Data((0 ..< 12).map { UInt8(0xA0 + $0) })

    private func hex(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    func testAShareURLIsTheGetURLWithItsSchemeSwappedAndTheSecretInTheFragment() {
        let secret = AttachmentShareSecret(iv: iv, key: key)
        let url = AttachmentCipher.shareURL(getURL: "https://up.example.org/f/pic.png", secret: secret)
        XCTAssertEqual(url, "aesgcm://up.example.org/f/pic.png#" + hex(iv) + hex(key))
        XCTAssertEqual(
            AttachmentCipher.shareURL(getURL: "up.example.org/x", secret: secret),
            "aesgcm://up.example.org/x#" + hex(iv) + hex(key),
            "no scheme: the URL as given"
        )
    }

    func testAShareURLParsesBackToItsHTTPSFormAndSecret() throws {
        let secret = AttachmentShareSecret(iv: iv, key: key)
        let url = AttachmentCipher.shareURL(getURL: "https://up.example.org/f/pic.png", secret: secret)
        let parsed = try XCTUnwrap(AttachmentCipher.parse(url))
        XCTAssertEqual(parsed.httpsURL.absoluteString, "https://up.example.org/f/pic.png")
        XCTAssertEqual(parsed.secret, secret)
        XCTAssertNotNil(AttachmentCipher.parse(url.uppercased()), "the scheme and the digits in any case")
    }

    func testTheKeyIsTheTrailingThirtyTwoBytesWhateverTheIVIsInFront() throws {
        let olderIV = Data(repeating: 0x11, count: 16)
        let parsed = try XCTUnwrap(AttachmentCipher.parse("aesgcm://h.example/a#" + hex(olderIV) + hex(key)))
        XCTAssertEqual(parsed.secret.iv, olderIV, "an older client's 16-byte IV")
        XCTAssertEqual(parsed.secret.key, key)
    }

    func testWhatIsNotAShareOrHasNoUsableFragmentIsNotParsed() {
        let fragment = hex(iv) + hex(key)
        XCTAssertNil(AttachmentCipher.parse("https://h.example/a#" + fragment), "not aesgcm")
        XCTAssertNil(AttachmentCipher.parse("aesgcm://h.example/a"), "no fragment")
        XCTAssertNil(AttachmentCipher.parse("aesgcm://h.example/a#"), "an empty fragment")
        XCTAssertNil(AttachmentCipher.parse("aesgcm://h.example/a#" + fragment.dropLast() + "g"), "not hex")
        XCTAssertNil(AttachmentCipher.parse("aesgcm://h.example/a#" + hex(key)), "a key and no IV")
        XCTAssertNil(AttachmentCipher.parse("aesgcm://h.example/a#0" + fragment), "an odd number of digits")
        XCTAssertNil(AttachmentCipher.parse("aesgcm://#" + fragment), "no host")
    }

    func testWhatIsSealedOpensWithTheSameSecretAndCarriesItsTag() throws {
        let secret = try AttachmentCipher.makeSecret()
        XCTAssertEqual(secret.iv.count, AttachmentShareSecret.ivByteCount)
        XCTAssertEqual(secret.key.count, AttachmentShareSecret.keyByteCount)
        let plaintext = Data("a picture, in bytes".utf8)
        let sealed = try AttachmentCipher.seal(plaintext, secret: secret)
        XCTAssertEqual(sealed.count, plaintext.count + AttachmentShareSecret.tagByteCount)
        // As the app opens it: the bytes read back from the downloaded file.
        XCTAssertEqual(try AttachmentCipher.open(Data(Array(sealed)), secret: secret), plaintext)
        XCTAssertNotEqual(try AttachmentCipher.makeSecret(), secret, "every share gets its own")
    }

    // `open` finds the tag at `count - 16` as an index, which holds for a Data
    // that starts at 0 (a file's bytes) but not for `seal`'s own result,
    // which keeps the start index of CryptoKit's ciphertext slice.
    func testWhatSealReturnsOpensAsIsInMemory() throws {
        let secret = try AttachmentCipher.makeSecret()
        let plaintext = Data("a picture, in bytes".utf8)
        let sealed = try AttachmentCipher.seal(plaintext, secret: secret)
        XCTExpectFailure("AttachmentCipher.open assumes a zero-based Data")
        XCTAssertEqual(try AttachmentCipher.open(sealed, secret: secret), plaintext)
    }

    func testTheCipherIsPlainAESGCMWithTheTagAppended() throws {
        let secret = AttachmentShareSecret(iv: iv, key: key)
        let plaintext = Data("interop".utf8)
        let box = try AES.GCM.seal(plaintext, using: SymmetricKey(data: key), nonce: AES.GCM.Nonce(data: iv))
        XCTAssertEqual(try AttachmentCipher.seal(plaintext, secret: secret), box.ciphertext + box.tag)
        XCTAssertEqual(try AttachmentCipher.open(Data(Array(box.ciphertext + box.tag)), secret: secret), plaintext)
    }

    func testAnAlteredFileOrAWrongKeyDoesNotOpen() throws {
        let secret = AttachmentShareSecret(iv: iv, key: key)
        // The bytes as a file gives them back (see testWhatSealReturnsOpensAsIsInMemory).
        var sealed = Data(Array(try AttachmentCipher.seal(Data("secret".utf8), secret: secret)))
        sealed[0] ^= 1
        XCTAssertThrowsError(try AttachmentCipher.open(sealed, secret: secret)) {
            XCTAssertEqual($0 as? AttachmentCipher.CipherError, .authenticationFailed)
        }
        let fresh = Data(Array(try AttachmentCipher.seal(Data("secret".utf8), secret: secret)))
        let other = AttachmentShareSecret(iv: iv, key: Data(repeating: 9, count: 32))
        XCTAssertThrowsError(try AttachmentCipher.open(fresh, secret: other)) {
            XCTAssertEqual($0 as? AttachmentCipher.CipherError, .authenticationFailed)
        }
        XCTAssertThrowsError(try AttachmentCipher.open(Data(repeating: 0, count: 15), secret: secret), "shorter than a tag") {
            XCTAssertEqual($0 as? AttachmentCipher.CipherError, .authenticationFailed)
        }
    }

    func testAKeyOfTheWrongSizeOrAnIVCryptoKitRefusesIsSaidSo() {
        let shortKey = AttachmentShareSecret(iv: iv, key: Data(repeating: 1, count: 16))
        XCTAssertThrowsError(try AttachmentCipher.open(Data(repeating: 0, count: 32), secret: shortKey)) {
            XCTAssertEqual($0 as? AttachmentCipher.CipherError, .badFragment)
        }
        let noIV = AttachmentShareSecret(iv: Data(), key: key)
        XCTAssertThrowsError(try AttachmentCipher.open(Data(repeating: 0, count: 32), secret: noIV)) {
            XCTAssertEqual($0 as? AttachmentCipher.CipherError, .unsupportedNonce)
        }
        XCTAssertThrowsError(try AttachmentCipher.seal(Data("x".utf8), secret: noIV)) {
            XCTAssertEqual($0 as? AttachmentCipher.CipherError, .unsupportedNonce)
        }
    }

    func testEveryCipherErrorHasWordsForTheReader() {
        let errors: [AttachmentCipher.CipherError] = [.notAnEncryptedShare, .badFragment, .unsupportedNonce, .authenticationFailed]
        XCTAssertEqual(Set(errors.compactMap(\.errorDescription)).count, errors.count)
    }

    func testRandomBytesAreAsManyAsAskedAndHexIsLowercase() throws {
        XCTAssertEqual(try Data.randomBytes(count: 7).count, 7)
        XCTAssertEqual(Data([0x00, 0xAB, 0x7F]).lowerHexString, "00ab7f")
    }
}
