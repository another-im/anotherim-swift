import Foundation
import UIKit
import XCTest
@testable import AnotherIM

/// Join a group: with a password the join waits for the group's answer, and an invite token stays out of the bookmark.
@MainActor
final class RoomJoinTests: XCTestCase {
    func testALinksTokenJoinsTheRoomAndIsNotBookmarked() async throws {
        let (runtime, transport) = try await makeRuntime()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "muc join_by_link": return "room@conf.example"
            case "muc room_info": return ["jid": "room@conf.example", "fetched": true, "features": [.string(RoomAddress.tokenInviteFeature)]]
            default: return .null
            }
        }
        let store = Muc2Store(runtime: runtime)
        let refused = await RoomJoin.join(
            api: runtime.api, muc2: store, owner: try BareJID("me@example.org"), room: try BareJID("room@conf.example"), nick: "me", password: "tok"
        )
        XCTAssertNil(refused)
        XCTAssertEqual(transport.last("muc", "join_by_link")?.args["uri"], "xmpp:room@conf.example?join;password=tok")
        XCTAssertEqual(transport.last("bookmarks", "join")?.args["password"] ?? "", "")
    }
}

/// A group's picture at 512 pixels a side whatever the screen's scale (item 33).
final class RoomPictureTests: XCTestCase {
    @MainActor
    func testAPhotoIsEncodedAt512PixelsASide() throws {
        let photo = UIGraphicsImageRenderer(size: CGSize(width: 2000, height: 1000), format: {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            return format
        }()).pngData { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 2000, height: 1000))
        }
        let png = try XCTUnwrap(RoomPicture.png(from: photo))
        let image = try XCTUnwrap(UIImage(data: png))
        XCTAssertEqual(image.size.width * image.scale, 512)
        XCTAssertEqual(image.size.height * image.scale, 256)
    }
}

/// The room's keys window hears each member once, until it closes (item 32).
@MainActor
final class RoomKeysListenerTests: XCTestCase {
    func testEachMemberIsHeardOnceUntilTheWindowCloses() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let listener = RoomKeysListener(env: env, owner: try BareJID("me@example.org"))
        listener.listen(to: ["ann@example.org", "bob@example.org"])
        let ann = listener.model(for: "ann@example.org")
        listener.listen(to: ["ann@example.org", "not an address"])
        XCTAssertTrue(listener.model(for: "ann@example.org") === ann)
        XCTAssertEqual(listener.models.count, 2)
        listener.stop()
        XCTAssertTrue(listener.models.isEmpty)
    }
}
