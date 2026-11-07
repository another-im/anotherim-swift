import Foundation
import XCTest
@testable import AnotherIM

/// The icon's count as the app writes it and the extension reads it: the
/// unread of each chat not muted, a chat read dropped, the file in the app
/// group read back as written, and nothing when there is no file.
final class AppUnreadMirrorTests: XCTestCase {
    private var saved: Data?

    override func setUpWithError() throws {
        try super.setUpWithError()
        saved = try? Data(contentsOf: AppSharedPaths.unreadMirrorURL())
    }

    override func tearDownWithError() throws {
        let url = try AppSharedPaths.unreadMirrorURL()
        if let saved {
            try saved.write(to: url, options: .atomic)
        } else {
            try? FileManager.default.removeItem(at: url)
        }
        try super.tearDownWithError()
    }

    func testTheCountIsTheSumAndAReadChatLeavesIt() {
        var mirror = AppUnreadMirror()
        mirror.set("a|x", 2)
        mirror.set("a|y", 3)
        XCTAssertEqual(mirror.total, 5)
        mirror.set("a|x", 0)
        XCTAssertEqual(mirror.chats, ["a|y": 3])
    }

    func testTheMirrorReadsBackAsWrittenAndIsEmptyWithoutAFile() throws {
        var mirror = AppUnreadMirror()
        mirror.set("me@example.org|bob@example.org", 4)
        try mirror.save()
        XCTAssertEqual(AppUnreadMirror.load(), mirror)

        try FileManager.default.removeItem(at: AppSharedPaths.unreadMirrorURL())
        XCTAssertEqual(AppUnreadMirror.load(), AppUnreadMirror())
        try Data("not json".utf8).write(to: AppSharedPaths.unreadMirrorURL())
        XCTAssertEqual(AppUnreadMirror.load(), AppUnreadMirror(), "unreadable: nothing")
    }
}
