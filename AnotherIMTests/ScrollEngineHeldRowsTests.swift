import UIKit
import XCTest
@testable import AnotherIM

/// A chat opened to an empty list: the keyboard read as over a list with no
/// window made its inset move, UIKit moved the offset after it, and the rows
/// handed over meanwhile waited for an update that might never come.
@MainActor
final class ScrollEngineHeldRowsTests: XCTestCase {
    private var host: ScrollEngineHost?

    override func tearDown() async throws {
        host?.close()
        host = nil
        try await super.tearDown()
    }

    func testAListWithNoWindowHasNoKeyboardOverIt() {
        let controller = ScrollEngineController()
        controller.loadViewIfNeeded()
        XCTAssertEqual(controller.keyboardOverlap, 0, "no size")
        controller.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        controller.view.layoutIfNeeded()
        XCTAssertEqual(controller.keyboardOverlap, 0, "a size, no window")
    }

    func testRowsHandedOverDuringUIKitsOwnScrollLandWhenItEnds() {
        let host = ScrollEngineHost()
        self.host = host
        host.pump(0.1)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 60))
        host.pump(0.2)
        let list = host.collectionView
        list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y - 600), animated: true)
        XCTAssertTrue(list.isScrollAnimating)
        let more = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 63))
        host.model.items = more
        host.turn()
        XCTAssertLessThan(list.numberOfItems(inSection: 0), more.count, "held while the list moves")
        // nothing else is handed over: the rows land on their own
        host.pump(until: { list.numberOfItems(inSection: 0) == more.count })
        XCTAssertEqual(list.numberOfItems(inSection: 0), more.count)
    }

    func testRowsHeldAndThenOvertakenAreNotPutBack() {
        let host = ScrollEngineHost()
        self.host = host
        host.pump(0.1)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 60))
        host.pump(0.2)
        let list = host.collectionView
        list.setContentOffset(CGPoint(x: 0, y: list.contentOffset.y - 600), animated: true)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 63))
        host.turn()
        // the move is cut short and newer rows are handed over while the held ones still wait
        list.setContentOffset(list.contentOffset, animated: false)
        XCTAssertFalse(list.isScrollAnimating)
        let newer = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 66))
        host.model.items = newer
        host.turn()
        XCTAssertEqual(list.numberOfItems(inSection: 0), newer.count)
        host.pump(0.5)
        XCTAssertEqual(list.numberOfItems(inSection: 0), newer.count, "the held rows came back over the newer ones")
    }

    func testAListReopenedAtItsEndFollowsARowThatLands() throws {
        let first = ScrollEngineHost()
        first.pump(0.1)
        var messages = ScrollEngineFixtures.messages(count: 60)
        first.model.items = ChatScreenLayout.buildItems(messages)
        first.pump(until: { first.model.leftPlace != nil })
        first.pump(0.3)
        let place = try XCTUnwrap(first.model.leftPlace)
        first.close()

        let host = ScrollEngineHost()
        self.host = host
        host.model.readerPlace = place
        host.model.items = ChatScreenLayout.buildItems(messages)
        host.pump(1.0)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        messages.append(ScrollEngineFixtures.message(index: 60))
        host.model.items = ChatScreenLayout.buildItems(messages)
        host.pump(0.5)
        XCTAssertTrue(host.isAtBottom, "the row it opened on was still held: \(host.geometry)")
    }
}
