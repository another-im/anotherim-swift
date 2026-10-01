import Foundation
import XCTest
@testable import AnotherIM

/// The notice the Notification Service Extension shows for a sealed push
/// (`AppPushNotice`): the sender and how many messages from them wait,
/// never a message text (the user: "plaintext messages will be never
/// included in the pushes"). The twins are anotherim-web's
/// `push/notice.ts` tests and the Android and desktop shells' notice tests.
final class PushNoticeTests: XCTestCase {
    private func summary(_ fields: String) throws -> AppPushSummary {
        let xml = """
        <x xmlns='jabber:x:data' type='submit'>\
        <field var='FORM_TYPE' type='hidden'><value>urn:xmpp:push:summary</value></field>\
        \(fields)</x>
        """
        guard case .summary(let value) = try AppPushPayload(xml: Data(xml.utf8)) else {
            XCTFail("not a summary")
            throw AppPushEncryptionError.invalidPayload
        }
        return value
    }

    func testSenderAndCount() throws {
        let s = try summary("""
        <field var='message-count'><value>3</value></field>\
        <field var='last-message-sender'><value>alice@example.org</value></field>\
        <field var='kind'><value>message</value></field>
        """)
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s.kind, .message)
        let notice = AppPushNotice.text(for: s)
        XCTAssertEqual(notice.title, "alice")
        XCTAssertEqual(notice.body, "3 new messages")
    }

    func testOneMessageAndOldServerWithoutCount() throws {
        let s = try summary("<field var='last-message-sender'><value>bob@example.org</value></field>")
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(AppPushNotice.text(for: s).body, "1 new message")
        XCTAssertEqual(AppPushNotice.newMessages(1), "1 new message")
        XCTAssertEqual(AppPushNotice.newMessages(2), "2 new messages")
    }

    /// An older server's body -- the text or a static one -- is never shown.
    func testBodyNeverShown() throws {
        let s = try summary("""
        <field var='last-message-sender'><value>bob@example.org</value></field>\
        <field var='last-message-body'><value>the secret text</value></field>
        """)
        let notice = AppPushNotice.text(for: s)
        XCTAssertFalse(notice.title.contains("secret"))
        XCTAssertFalse(notice.body.contains("secret"))
        XCTAssertEqual(notice.body, "1 new message")
    }

    func testCall() throws {
        let s = try summary("""
        <field var='last-message-sender'><value>carol@example.org</value></field>\
        <field var='kind'><value>call</value></field>
        """)
        XCTAssertEqual(s.kind, .call)
        XCTAssertEqual(AppPushNotice.text(for: s).title, "Call from carol")
    }

    func testNoSender() throws {
        let s = try summary("<field var='message-count'><value>2</value></field>")
        let notice = AppPushNotice.text(for: s)
        XCTAssertEqual(notice.title, "another.im")
        XCTAssertEqual(notice.body, "2 new messages")
        XCTAssertEqual(AppPushNotice.displayName("room@conference.example.org/nick"), "room")
        XCTAssertEqual(AppPushNotice.displayName("example.org"), "example.org")
    }
}
