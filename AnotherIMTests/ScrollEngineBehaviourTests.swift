import UIKit
import XCTest
@testable import AnotherIM

/// The chat list in a window, with the real rows: what it guarantees the
/// reader. It opens at the newest row and sticks there as rows land; a
/// reader in the middle is not moved by rows landing below, above, or
/// growing above them; a page prepended keeps the row they read where it
/// was; the composer and the keyboard push the end up with them; a jump
/// lands on its row; a short chat hangs from the composer.
@MainActor
final class ScrollEngineBehaviourTests: XCTestCase {
    private var host: ScrollEngineHost?

    // The async tearDown runs on the main actor, where the host lives.
    override func tearDown() async throws {
        host?.close()
        host = nil
        try await super.tearDown()
    }

    private func open(count: Int, width: CGFloat = 390) -> ScrollEngineHost {
        let host = ScrollEngineHost(width: width)
        self.host = host
        host.pump(0.1)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: count))
        host.pump(0.2)
        return host
    }

    private func append(_ host: ScrollEngineHost, _ messages: inout [TackyMessage], index: Int) {
        messages.append(ScrollEngineFixtures.message(index: index))
        var rows = host.model.items
        if !ChatScreenLayout.appendLast(of: messages, to: &rows, isGroupChat: false, highlightedTimestamp: nil) {
            rows = ChatScreenLayout.buildItems(messages)
        }
        host.model.items = rows
        host.pump(0.03)
    }

    /// The bottom edge of the newest row, relative to the viewport's bottom edge over the composer.
    private func lastRowOverhang(_ host: ScrollEngineHost) -> CGFloat {
        let view = host.collectionView
        guard let last = host.visibleRows().last else { return .nan }
        return last.frame.maxY - (view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom)
    }

    // MARK: Opening

    func testOpensAtTheNewestRowWithRealHeights() {
        let host = open(count: 200)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1, "the newest row ends at the composer")
        XCTAssertEqual(host.model.atBottom, true)
        // Rows on screen are measured, not the 60-pt estimate: a long one wraps.
        let heights = Set(host.visibleRows().map(\.frame.height))
        XCTAssertGreaterThan(heights.count, 2, "\(heights)")
    }

    func testAListMadeWithItsRowsOpensAtTheNewestRow() {
        let host = ScrollEngineHost()
        self.host = host
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 200))
        host.pump(0.3)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
    }

    func testAListMadeAnewOpensWhereTheLastOneWasLeft() throws {
        let first = open(count: 200)
        XCTAssertNil(first.model.leftPlace, "at the newest row there is no place to keep")
        first.model.scroll(.scrollToItem(id: first.model.items[120].id, position: .top, animated: false))
        // told a main-queue turn after the list got there: waited for, not pumped for a fixed while
        first.pump(until: { first.model.leftPlace != nil })
        let place = try XCTUnwrap(first.model.leftPlace)
        let rows = first.model.items
        first.close()

        let host = ScrollEngineHost()
        self.host = host
        host.model.readerPlace = place
        host.model.items = rows
        host.pump(until: { host.model.leftPlace?.id == place.id })
        XCTAssertFalse(host.isAtBottom, host.geometry)
        let top = host.collectionView.adjustedContentInset.top
        XCTAssertEqual(host.screenY(of: place.id) ?? 0, top + place.offset, accuracy: 2, host.geometry)
        XCTAssertEqual(host.model.leftPlace?.id, place.id)
    }

    func testAShortChatHangsFromTheComposer() {
        let host = open(count: 3)
        XCTAssertTrue(host.isAtBottom)
        XCTAssertTrue(host.isAtTop, "nothing to scroll")
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1, "the rows end at the composer, with the room above them")
        XCTAssertGreaterThan(host.visibleRows().first?.frame.minY ?? 0, 200)
    }

    func testAnEmptiedListFillsAgainAtTheBottom() {
        let host = open(count: 100)
        host.model.items = []
        host.pump(0.05)
        XCTAssertEqual(host.collectionView.numberOfItems(inSection: 0), 0)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 60, from: 1000))
        host.pump(0.1)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id)
    }

    // MARK: Rows landing

    func testLiveRowsStickToTheBottom() {
        let host = open(count: 40)
        var messages = ScrollEngineFixtures.messages(count: 40)
        for index in 40 ..< 46 {
            append(host, &messages, index: index)
            XCTAssertTrue(host.isAtBottom, "after row \(index): \(host.geometry)")
            XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id)
            XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        }
    }

    func testAReaderInTheMiddleIsNotMovedByRowsBelow() {
        let host = open(count: 100)
        var messages = ScrollEngineFixtures.messages(count: 100)
        let view = host.collectionView
        view.contentOffset.y -= 1500
        host.pump(0.05)
        let anchor = try! XCTUnwrap(host.visibleRows().first) // swiftlint:disable:this force_try
        let anchorY = host.screenY(of: anchor.id)
        for index in 100 ..< 104 {
            append(host, &messages, index: index)
            XCTAssertEqual(host.screenY(of: anchor.id), anchorY)
        }
        XCTAssertFalse(host.isAtBottom)
        XCTAssertEqual(host.model.atBottom, false)
    }

    func testAnOlderPageKeepsTheRowReadInPlace() {
        let host = open(count: 50)
        host.scrollToTop()
        host.pump(0.05)
        for page in 1 ... 3 {
            // The first message in view (the day separator over it moves up with the page).
            let anchor = try! XCTUnwrap(host.visibleRows().first { $0.id.hasPrefix("m:") }) // swiftlint:disable:this force_try
            let anchorY = try! XCTUnwrap(host.screenY(of: anchor.id)) // swiftlint:disable:this force_try
            host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 50 + 50 * page, from: -50 * page))
            host.pump(0.05)
            XCTAssertEqual(host.screenY(of: anchor.id) ?? 0, anchorY, accuracy: 0.5, "page \(page)")
            XCTAssertFalse(host.isAtTop, "the page is above the reader")
            // The rows of the page are real once scrolled to: the way up is as long as they are.
            XCTAssertGreaterThan(host.collectionView.contentOffset.y, 1000)
        }
    }

    func testARowAboveGrowingDoesNotMoveTheRowsRead() {
        let host = open(count: 100)
        var messages = ScrollEngineFixtures.messages(count: 100)
        let anchor = try! XCTUnwrap(host.visibleRows().first) // swiftlint:disable:this force_try
        let anchorY = host.screenY(of: anchor.id)
        // A reaction lands on a row far above (measured already): its height changes, the reader does not move.
        messages[10] = ScrollEngineFixtures.message(index: 10, reactions: ["🎉": 3])
        patch(host, messages, 10)
        XCTAssertEqual(host.screenY(of: anchor.id), anchorY)
        XCTAssertTrue(host.isAtBottom)
        // And one on the newest row, on screen: the row is measured again and stays at the composer.
        let before = host.visibleRows().last?.frame.height ?? 0
        messages[99] = ScrollEngineFixtures.message(index: 99, reactions: ["🎉": 3])
        patch(host, messages, 99)
        let after = host.visibleRows().last?.frame.height ?? 0
        XCTAssertGreaterThanOrEqual(after, before, "the reaction pill shares the time line (anotherim-js), a hair taller at most")
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
    }

    private func patch(_ host: ScrollEngineHost, _ messages: [TackyMessage], _ index: Int) {
        var rows = host.model.items
        guard let at = rows.firstIndex(where: { $0.rowTimestamp == messages[index].timestamp }) else { return XCTFail("row \(index) not drawn") }
        rows[at] = ChatScreenLayout.item(at: index, in: messages, isGroupChat: false, highlightedTimestamp: nil)
        host.model.items = rows
        host.pump(0.03)
    }

    // MARK: The viewport

    func testTheComposerGrowingPushesTheEndUp() {
        let host = open(count: 100)
        host.model.insets.bottom += 120
        host.pump(0.05)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        host.model.insets.bottom -= 120
        host.pump(0.05)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
    }

    func testTheBarGrowingKeepsTheRowReadUnderIt() {
        let host = open(count: 100)
        host.collectionView.contentOffset.y -= 1000
        host.pump(0.05)
        let anchor = try! XCTUnwrap(host.visibleRows().first) // swiftlint:disable:this force_try
        let anchorY = try! XCTUnwrap(host.screenY(of: anchor.id)) // swiftlint:disable:this force_try
        host.model.insets.top += 44
        host.pump(0.05)
        XCTAssertEqual(host.screenY(of: anchor.id) ?? 0, anchorY + 44, accuracy: 1, "the row keeps its distance under the bar")
    }

    func testTheKeyboardShrinkingTheListKeepsTheEnd() {
        let host = open(count: 100)
        host.window.rootViewController?.view.frame.size.height -= 300
        host.pump(0.1)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        host.window.rootViewController?.view.frame.size.height += 300
        host.pump(0.1)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
    }

    func testAResizedWindowMeasuresTheRowsAgain() {
        let host = open(count: 100)
        let before = host.visibleRows()
        host.window.frame.size.width = 320
        host.pump(0.3)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        let after = host.visibleRows()
        XCTAssertTrue(after.allSatisfy { $0.frame.width == 320 })
        // The long rows wrap into more lines on the narrow list.
        let grown = after.filter { row in before.contains { $0.id == row.id && $0.frame.height + 10 < row.frame.height } }
        XCTAssertFalse(grown.isEmpty, "\(before.map(\.frame.height)) -> \(after.map(\.frame.height))")
    }

    func testALargerTypeSizeMeasuresTheRowsAgain() {
        let host = open(count: 100)
        let before = host.visibleRows()
        host.window.traitOverrides.preferredContentSizeCategory = .accessibilityLarge
        host.pump(0.3)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        let after = host.visibleRows()
        let grown = after.filter { row in before.contains { $0.id == row.id && $0.frame.height + 10 < row.frame.height } }
        XCTAssertFalse(grown.isEmpty, "\(before.map(\.frame.height)) -> \(after.map(\.frame.height))")
    }

    func testAnotherMeasureTokenMeasuresTheRowsOffScreenAgain() throws {
        // A code block in its frame is one line and the frame's padding; as
        // written it is three lines, the fences too. With "Format text"
        // turned off while the row is off screen, its cached height would
        // stand until the token says every row is to be measured again.
        defer { UserDefaults.standard.removeObject(forKey: MessageStyling.defaultsKey) }
        UserDefaults.standard.set(true, forKey: MessageStyling.defaultsKey)
        var fenced = ScrollEngineFixtures.message(index: 0).raw.objectValue
        fenced["content"] = ["type": "text", "body": "```\nls -la\n```"]
        fenced["styled"] = .array([.object(["kind": "pre", "text": "ls -la", "lang": "", "fence": .bool(true)])])
        let messages = [TackyMessage(.object(fenced))] + ScrollEngineFixtures.messages(count: 199, from: 1)
        let host = ScrollEngineHost()
        self.host = host
        host.pump(0.1)
        host.model.items = ChatScreenLayout.buildItems(messages)
        host.pump(0.2)
        let target = try XCTUnwrap(host.model.items.first { $0.message != nil }).id

        host.model.scroll(.scrollToItem(id: target, position: .top, animated: false))
        host.pump(0.2)
        let framed = try XCTUnwrap(host.visibleRows().first { $0.id == target }).frame.height
        host.model.scroll(.scrollToBottom(animated: false))
        host.pump(until: { host.isAtBottom })
        host.pump(0.1)
        XCTAssertNil(host.visibleRows().first { $0.id == target }, "off screen now")

        UserDefaults.standard.set(false, forKey: MessageStyling.defaultsKey)
        host.model.measureToken &+= 1
        host.pump(0.2)
        host.model.scroll(.scrollToItem(id: target, position: .top, animated: false))
        host.pump(0.2)
        let plain = try XCTUnwrap(host.visibleRows().first { $0.id == target }).frame.height
        XCTAssertGreaterThan(plain, framed + 8, "\(framed) -> \(plain): the fences' two lines, the frame's padding gone")
        XCTAssertEqual(host.screenY(of: target) ?? 0, host.collectionView.adjustedContentInset.top, accuracy: 1)
    }

    // MARK: Commands and signals

    func testJumpToARowCentersItEvenAcrossUnmeasuredRows() {
        let host = open(count: 400)
        let target = host.model.items[40].id
        host.model.scroll(.scrollToItem(id: target, position: .center, animated: true))
        let view = host.collectionView
        let centering = { () -> (row: CGFloat, middle: CGFloat) in
            let frame = view.layoutAttributesForItem(at: IndexPath(item: 40, section: 0))?.frame ?? .zero
            let middle = view.contentOffset.y + view.adjustedContentInset.top + (view.bounds.height - view.adjustedContentInset.top - view.adjustedContentInset.bottom) / 2
            return (frame.midY, middle)
        }
        // The animation lands when it lands: a loaded machine runs it late.
        host.pump(until: { abs(centering().row - centering().middle) <= 2 && !view.isScrollAnimating })
        host.pump(0.1)
        XCTAssertEqual(centering().row, centering().middle, accuracy: 2)
        XCTAssertFalse(host.isAtBottom)

        host.model.scroll(.scrollToBottom(animated: true))
        host.pump(until: { host.isAtBottom })
        host.pump(0.1)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        host.model.scroll(.scrollToItem(id: target, position: .top, animated: false))
        host.pump(0.1)
        XCTAssertEqual(host.screenY(of: target) ?? 0, view.adjustedContentInset.top, accuracy: 1)
    }

    /// a jump at once across rows never measured lands on its row: the settle reads the rows it lands among until nothing moves
    func testAJumpWithoutAnimationAcrossUnmeasuredRowsLandsOnItsRow() {
        for (count, index, position) in [(400, 40, ScrollEngineScrollPosition.center), (1000, 3, .top), (1000, 500, .bottom), (2000, 10, .center)] {
            let host = open(count: count)
            let target = host.model.items[index].id
            host.model.scroll(.scrollToItem(id: target, position: position, animated: false))
            host.pump(0.1)
            let view = host.collectionView
            let frame = view.layoutAttributesForItem(at: IndexPath(item: index, section: 0))?.frame ?? .zero
            let top = view.contentOffset.y + view.adjustedContentInset.top
            let bottom = view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom
            let landed: CGFloat = switch position {
            case .top: frame.minY - top
            case .center: frame.midY - (top + bottom) / 2
            case .bottom: frame.maxY - bottom
            }
            XCTAssertEqual(landed, 0, accuracy: 2, "\(count) rows, row \(index) at \(position): \(host.geometry)")
            host.close()
        }
    }

    func testReachingTheTopAsksForOlderRowsOnce() {
        let host = open(count: 50)
        XCTAssertEqual(host.model.reachedTop, 0)
        host.scrollToTop()
        host.pump(0.05)
        XCTAssertEqual(host.model.reachedTop, 1)
        host.collectionView.contentOffset.y += 5
        host.pump(0.02)
        XCTAssertEqual(host.model.reachedTop, 1, "still in the zone: not again")
        // A page too short to leave the zone asks for the next one by itself.
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 51, from: -1))
        host.pump(0.05)
        XCTAssertEqual(host.model.reachedTop, 1, "one row fills the zone")
        host.scrollToTop()
        host.pump(0.05)
        XCTAssertEqual(host.model.reachedTop, 2)
    }

    func testAtBottomIsToldOnlyWhenItChanges() {
        let host = open(count: 100)
        host.model.atBottomChanges.removeAll()
        host.collectionView.contentOffset.y -= 400
        host.pump(0.05)
        host.collectionView.contentOffset.y -= 400
        host.pump(0.05)
        host.model.scroll(.scrollToBottom(animated: false))
        // Told a main-queue turn after the list got there: waited for, not pumped for a fixed while.
        host.pump(until: { host.model.atBottomChanges.count >= 2 })
        host.pump(0.05)
        XCTAssertEqual(host.model.atBottomChanges, [false, true])
    }
}

extension ScrollEngineBehaviourTests {
    /// a row not measured yet is the mean of the rows measured, each once however often it was measured again
    func testAnEstimateIsTheMeanOfTheRowsMeasuredEachCountedOnce() throws {
        let host = open(count: 50)
        var messages = ScrollEngineFixtures.messages(count: 50)
        for step in 0 ..< 20 {
            messages[48] = ScrollEngineFixtures.message(index: 48, reactions: step % 2 == 0 ? ["👍": 3] : [:])
            var rows = host.model.items
            let at = try XCTUnwrap(rows.firstIndex { $0.rowTimestamp == messages[48].timestamp })
            rows[at] = ChatScreenLayout.item(at: 48, in: messages, isGroupChat: false, highlightedTimestamp: nil)
            host.model.items = rows
            host.pump(0.03)
        }
        let layout = try XCTUnwrap(host.collectionView.collectionViewLayout as? ScrollEngineLayout)
        let measured = layout.rows.heights.indices.filter { layout.rows.measured[$0] && host.model.items[$0].estimateClass == 0 }
        let mean = measured.map { layout.rows.heights[$0] }.reduce(0, +) / CGFloat(measured.count)

        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 100, from: -50))
        host.pump(0.05)
        let estimated = try XCTUnwrap(host.model.items.indices.first { host.model.items[$0].estimateClass == 0 && !layout.rows.measured[$0] })
        XCTAssertEqual(layout.rows.heights[estimated], mean, accuracy: 0.5, "\(measured.count) rows measured")
    }
}

extension ScrollEngineBehaviourTests {
    /// the composer grows after the list's first layout (a draft of several lines, a reply bar): the drawn rows of a
    /// chat shorter than the screen end over it, not behind it, with one layout for the change and none after
    func testAShortChatsRowsRiseOverAComposerThatGrowsAfterTheOpening() throws {
        for count in [3, 9] {
            let host = open(count: count)
            let view = host.collectionView
            host.model.insets.bottom += 120
            host.pump(0.05)
            let work = mainThreadCPUTime()
            let offset = view.contentOffset.y
            host.pump(0.3)
            XCTAssertLessThan(mainThreadCPUTime() - work, 0.05, "\(count) rows: nothing runs once the change is laid out")
            XCTAssertEqual(view.contentOffset.y, offset, "\(count) rows")
            let last = try XCTUnwrap(view.visibleCells.map(\.frame).max { $0.maxY < $1.maxY })
            let composerTop = view.contentOffset.y + view.bounds.height - view.adjustedContentInset.bottom
            XCTAssertEqual(last.maxY, composerTop, accuracy: 1, "\(count) rows: \(host.geometry)")
            host.close()
        }
    }
}
