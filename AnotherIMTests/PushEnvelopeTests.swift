import CryptoKit
import Foundation
import XCTest
@testable import AnotherIM

/// The push envelope as anotherim-server's mod_apush seals it (`seal/2`:
/// version 1, HKDF-SHA256 with 32 zero bytes of salt and `apush-v2` as the
/// info, AES-256-GCM with `apush-v2` as the associated data), and as
/// libtacky's box seals version 2; the JSON summary inside; what the
/// notification says; the publish-options mod_apush reads.
final class PushEnvelopeTests: XCTestCase {
    private let label = Data("apush-v2".utf8)

    private func seal(_ json: String, version: UInt8 = 1) throws -> String {
        let recipient = try Curve25519.KeyAgreement.PublicKey(
            rawRepresentation: XCTUnwrap(Data(base64Encoded: AppPushEncryption.publicKeyBase64()))
        )
        let ephemeral = Curve25519.KeyAgreement.PrivateKey()
        let shared = try ephemeral.sharedSecretFromKeyAgreement(with: recipient)
        let info = version == 1 ? label : label + ephemeral.publicKey.rawRepresentation + recipient.rawRepresentation
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(repeating: 0, count: 32), sharedInfo: info, outputByteCount: 32)
        let box = try AES.GCM.seal(Data(json.utf8), using: key, authenticating: label)
        var envelope = Data([version])
        envelope += ephemeral.publicKey.rawRepresentation
        envelope += Data(box.nonce)
        envelope += box.tag
        envelope += box.ciphertext
        return envelope.base64EncodedString()
    }

    func testAMessageSummaryOpens() throws {
        let json = #"{"v":2,"kind":"message","account":"ann@example.org","chat":"bob@example.org","name":"Bob","count":3,"id":"m1"}"#
        let payload = try AppPushEncryption.decryptPayload(seal(json))
        var summary = AppPushSummary(account: "ann@example.org", chat: "bob@example.org", name: "Bob", nick: nil, count: 3)
        summary.ids = ["m1"]
        XCTAssertEqual(payload, .summary(summary))
    }

    func testACallSummaryOpensWithItsSessionAndMedia() throws {
        let json = #"{"v":2,"kind":"call","account":"ann@example.org","chat":"bob@example.org","id":"sid-1","media":["audio","video"],"name":"Bob"}"#
        guard case .call(let call) = try AppPushEncryption.decryptPayload(seal(json)) else {
            return XCTFail("not read as a call")
        }
        XCTAssertEqual(call.sender, "bob@example.org")
        XCTAssertEqual(call.sessionID, "sid-1")
        XCTAssertEqual(call.media, [.audio, .video])
        XCTAssertEqual(call.name, "Bob")
        XCTAssertEqual(call.account, "ann@example.org")
    }

    func testVersionTwoOpensAndAWakeIsAWake() throws {
        XCTAssertEqual(try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"wake","account":"ann@example.org"}"#, version: 2)), .wake)
    }

    func testAReadPushNamesTheChatToWithdraw() throws {
        XCTAssertEqual(
            try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"read","account":"ann@example.org","chat":"bob@example.org"}"#, version: 2)),
            .read(account: "ann@example.org", chat: "bob@example.org")
        )
        XCTAssertEqual(
            try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"message","account":"ann@x","chat":"bob@x","count":0}"#, version: 2)),
            .read(account: "ann@x", chat: "bob@x")
        )
        XCTAssertThrowsError(try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"read","account":"ann@x"}"#, version: 2)))
    }

    func testAReadPushTakesItsChatOutOfTheUnreadMirror() async throws {
        let kept = AppUnreadMirror.load()
        defer { try? kept.save() }
        let read = AppPushThread.identifier(account: "ann@example.org", chat: "bob@example.org")
        let other = AppPushThread.identifier(account: "ann@example.org", chat: "eve@example.org")
        try AppUnreadMirror(chats: [read: 3, other: 2]).save()

        await AppPushReadWithdrawal.withdraw(account: "Ann@example.org", chat: "Bob@example.org/phone")
        XCTAssertEqual(AppUnreadMirror.load().chats, [other: 2])
        XCTAssertEqual(AppUnreadMirror.load().total, 2)
    }

    func testAPushCountIsBoundedAndTheIconsSumCannotOverflow() throws {
        let json = #"{"v":2,"kind":"message","account":"ann@x","chat":"bob@x","count":9223372036854775807}"#
        guard case .summary(let summary) = try AppPushEncryption.decryptPayload(seal(json, version: 2)) else {
            return XCTFail("not a message summary")
        }
        XCTAssertEqual(summary.count, AppPushSummary.maximumCount)
        XCTAssertEqual(AppUnreadMirror(chats: ["a": .max, "b": .max, "c": 1]).total, .max)
        XCTAssertEqual(AppUnreadMirror(chats: ["a": 3, "b": 2]).total, 5)
    }

    func testACallEndPushNamesTheCallAndWhyItIsOver() throws {
        // mod_apush's call-end push (anotherim-server ae9f194): another
        // device answered or declined, or the caller gave up.
        XCTAssertEqual(
            try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"callend","account":"ann@example.org","chat":"bob@example.org","id":"sid-1","reason":"elsewhere"}"#)),
            .callEnd(AppCallEndPush(account: "ann@example.org", caller: "bob@example.org", sessionID: "sid-1", reason: .elsewhere))
        )
        XCTAssertEqual(
            try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"callend","account":"ann@x","chat":"bob@x","id":"sid-2","reason":"retracted"}"#, version: 2)),
            .callEnd(AppCallEndPush(account: "ann@x", caller: "bob@x", sessionID: "sid-2", reason: .retracted))
        )
        // A reason this build does not know still ends the ring.
        guard case .callEnd(let end) = try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"callend","chat":"bob@x","id":"sid-3","reason":"later"}"#)) else {
            return XCTFail("not read as a call end")
        }
        XCTAssertEqual(end.reason, .elsewhere)
        XCTAssertThrowsError(try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"callend","chat":"bob@x"}"#)))
    }

    func testAnEnvelopeUnderAnotherLabelOrForgedDoesNotOpen() throws {
        let json = #"{"v":2,"kind":"wake"}"#
        var bytes = try XCTUnwrap(Data(base64Encoded: seal(json)))
        bytes[bytes.count - 1] ^= 1
        XCTAssertThrowsError(try AppPushEncryption.decryptPayload(bytes.base64EncodedString()))
        XCTAssertThrowsError(try AppPushEncryption.decryptPayload(seal(#"{"kind":"nonsense"}"#)))
        XCTAssertThrowsError(try AppPushEncryption.decryptPayload(seal(json, version: 3)))
    }

    func testTheNoticeSaysWhoAndHowManyNeverWhat() {
        let contact = AppPushSummary(account: "ann@x", chat: "bob@x", name: "Bob", nick: nil, count: 1)
        XCTAssertEqual(AppPushTitle.title(for: contact, isRoom: { _ in false }), "Bob")
        let unnamed = AppPushSummary(account: "ann@x", chat: "bob@x", name: nil, nick: nil, count: 3)
        XCTAssertEqual(AppPushTitle.title(for: unnamed, isRoom: { _ in false }), "bob")
        let room = AppPushSummary(account: "ann@x", chat: "room@conf.x", name: "Team", nick: "carol", count: 2)
        XCTAssertEqual(AppPushTitle.title(for: room, isRoom: { _ in true }), "carol · Team")
        XCTAssertEqual(AppPushTitle.body(count: 1), "1 new message")
        XCTAssertEqual(AppPushTitle.body(count: 3), "3 new messages")
    }

    /// A contact request's push (kind subscribe): who asks and their line,
    /// on the thread of their chat.
    func testAContactRequestPushSaysWhoAsksAndTheirLine() throws {
        let payload = try AppPushEncryption.decryptPayload(
            seal(#"{"v":2,"kind":"subscribe","account":"ann@x","chat":"reed@y","name":"Reed","status":" hi,  from the meetup "}"#)
        )
        guard case .summary(let summary) = payload else {
            return XCTFail("not a summary: \(payload)")
        }
        XCTAssertTrue(summary.isContactRequest)
        XCTAssertEqual(summary.chat, "reed@y")
        XCTAssertEqual(AppPushTitle.title(for: summary, isRoom: { _ in false }), "Reed")
        XCTAssertEqual(AppPushTitle.contactRequestBody(summary.requestLine), "Wants to be your contact: hi, from the meetup")
        XCTAssertEqual(AppPushTitle.contactRequestBody(""), "Wants to be your contact")
        XCTAssertThrowsError(try AppPushEncryption.decryptPayload(seal(#"{"v":2,"kind":"subscribe","account":"ann@x"}"#)))
    }

    func testTheRegistrationAsksMod_apushForCallsOnlyOnPushKit() {
        XCTAssertEqual(AppPushConfiguration.registrationOptions(voIP: true, encryptionPublicKey: "K")["apushCalls"], "only")
        XCTAssertNil(AppPushConfiguration.registrationOptions(voIP: false, encryptionPublicKey: "K")["apushCalls"])
        XCTAssertEqual(AppPushConfiguration.registrationOptions(voIP: false, encryptionPublicKey: "K")["apushEncryptionPublicKey"], "K")
    }

    func testOnlyTheAPNsTokenAsksForReadPushes() {
        XCTAssertEqual(AppPushConfiguration.registrationOptions(voIP: false, encryptionPublicKey: "K")["apushRead"], "1")
        XCTAssertNil(AppPushConfiguration.registrationOptions(voIP: true, encryptionPublicKey: "K")["apushRead"])
    }

    func testTheModuleFollowsTheProfilesAPSEnvironment() {
        func profile(_ aps: String, key: String = "aps-environment") -> Data {
            Data([0x30, 0x82, 0x3C, 0x00]) + Data("""
            <?xml version="1.0" encoding="UTF-8"?>
            <plist version="1.0"><dict><key>Entitlements</key><dict>\
            <key>\(key)</key><string>\(aps)</string></dict></dict></plist>
            """.utf8) + Data([0xA0, 0x82, 0x00])
        }
        XCTAssertEqual(AppPushConfiguration.apsEnvironment(profile: profile("development")), "development")
        XCTAssertEqual(AppPushConfiguration.apsEnvironment(profile: profile("production")), "production")
        let mac = "com.apple.developer.aps-environment"
        XCTAssertEqual(AppPushConfiguration.apsEnvironment(profile: profile("development", key: mac)), "development")
        XCTAssertEqual(AppPushConfiguration.apsEnvironment(profile: profile("production", key: mac)), "production")
        XCTAssertNil(AppPushConfiguration.apsEnvironment(profile: Data([0x30, 0x82])))
    }

    /// a call on the public path comes as an alert the extension words; the call's end finds it by its session
    func testACallToldByANoticeNamesTheCallerAndIsFoundByItsSession() {
        let named = AppCallPush(sender: "ann@example.org/phone", sessionID: "tk-1", media: [.audio, .video], name: "Ann", account: "me@example.org")
        let bare = AppCallPush(sender: "Ann@Example.org/phone", sessionID: "tk-2", media: [.audio], name: nil, account: "me@example.org")
        XCTAssertEqual(AppPushTitle.callTitle(named), "Ann")
        XCTAssertEqual(AppPushTitle.callTitle(bare), "ann")
        XCTAssertEqual(AppPushTitle.callBody(video: true), "Incoming video call")
        XCTAssertEqual(AppPushTitle.callBody(video: false), "Incoming call")
        let delivered: [(identifier: String, userInfo: [AnyHashable: Any])] = [
            ("a", [AppPushCallNotice.sessionKey: "tk-1"]), ("b", [AppPushCallNotice.sessionKey: "tk-2"]), ("c", [:])
        ]
        XCTAssertEqual(AppPushCallNotice.identifiers(of: "tk-1", in: delivered), ["a"])
        XCTAssertEqual(AppPushCallNotice.identifiers(of: "tk-9", in: delivered), [])
        XCTAssertEqual(AppPushCallNotice.identifiers(of: "", in: delivered), [], "a notice with no session is no call's")
    }
}
