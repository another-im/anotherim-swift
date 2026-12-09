import Foundation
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
