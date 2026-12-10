import XCTest
@testable import AnotherIM

/// The Chats tab tapped again: one step a tap, the list to its start, then the first tab.
final class ChatListRetapTests: XCTestCase {
    func testAListScrolledDownGoesToItsStartWhateverTheTab() {
        XCTAssertEqual(ChatListRetap.step(isAtTop: false, activeFolder: "groups", firstFolder: "all"), .toTop)
        XCTAssertEqual(ChatListRetap.step(isAtTop: false, activeFolder: "all", firstFolder: "all"), .toTop)
    }

    func testAListAtItsStartGoesToTheFirstTab() {
        XCTAssertEqual(ChatListRetap.step(isAtTop: true, activeFolder: "groups", firstFolder: "all"), .firstTab("all"))
    }

    func testTheFirstTabAtItsStartStaysThere() {
        XCTAssertEqual(ChatListRetap.step(isAtTop: true, activeFolder: "all", firstFolder: "all"), .toTop)
    }

    func testWithNoTabsShownOnlyTheStartIsLeft() {
        XCTAssertEqual(ChatListRetap.step(isAtTop: true, activeFolder: "groups", firstFolder: nil), .toTop)
    }

    func testThreeTapsFromAScrolledThirdTab() {
        var isAtTop = false
        var folder = "groups"
        var steps: [ChatListRetap] = []
        for _ in 0 ..< 3 {
            let step = ChatListRetap.step(isAtTop: isAtTop, activeFolder: folder, firstFolder: "all")
            steps.append(step)
            switch step {
            case .toTop: isAtTop = true
            case .firstTab(let id): folder = id
            }
        }
        XCTAssertEqual(steps, [.toTop, .firstTab("all"), .toTop])
    }
}
