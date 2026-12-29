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
        // a short chat hangs from the composer too
        for count in [100, 2] {
            let host = open(count: count)
            for change: CGFloat in [120, -120] {
                host.model.insets.bottom += change
                host.pump(0.05)
                XCTAssertTrue(host.isAtBottom, host.geometry)
                XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1, host.geometry)
            }
        }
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

    func testRowsHeldDuringAnAnimationDoNotComeBackOverNewerOnes() {
        let host = open(count: 100)
        var messages = ScrollEngineFixtures.messages(count: 100)
        let view = host.collectionView
        view.contentOffset.y -= 3000
        host.pump(0.05)
        host.model.scroll(.scrollToBottom(animated: true))
        host.pump(0.03)
        append(host, &messages, index: 100)
        XCTAssertEqual(view.numberOfItems(inSection: 0), host.model.items.count - 1, "held while the animation runs")
        // a finger takes the list from the animation, more rows land, the finger lets go
        view.delegate?.scrollViewWillBeginDragging?(view)
        append(host, &messages, index: 101)
        XCTAssertEqual(view.numberOfItems(inSection: 0), host.model.items.count)
        view.delegate?.scrollViewDidEndDecelerating?(view)
        host.pump(0.05)
        XCTAssertEqual(view.numberOfItems(inSection: 0), host.model.items.count, "the newest rows stay")
    }

    func testReachingTheTopAsksForOlderRowsOnce() {
        let host = open(count: 50)
        XCTAssertEqual(host.model.reachedTop, 0)
        host.scrollToTop()
        XCTAssertEqual(host.model.reachedTop, 0, "told on the next turn, not in the middle of an update")
        host.pump(until: { host.model.reachedTop >= 1 })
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
        host.pump(until: { host.model.reachedTop >= 2 })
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

// MARK: - Paging
extension ScrollEngineBehaviourTests {
    /// Pages whose oldest row of the window and newest row of the page are one author's: the corners that join
    /// them do not keep the list from asking again.
    func testPagingUpTwiceAsksForTheSecondOlderPage() {
        let host = open(count: 50)
        host.scrollToTop()
        host.pump(until: { host.model.reachedTop >= 1 })
        host.pump(0.05)
        XCTAssertEqual(host.model.reachedTop, 1)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 80, from: -30))
        host.pump(0.05)
        XCTAssertEqual(host.model.reachedTop, 1, "the page left the zone")
        host.scrollToTop()
        host.pump(until: { host.model.reachedTop >= 2 })
        host.pump(0.05)
        XCTAssertEqual(host.model.reachedTop, 2, "the second older page")
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 110, from: -60))
        host.pump(0.05)
        host.scrollToTop()
        host.pump(until: { host.model.reachedTop >= 3 })
        host.pump(0.05)
        XCTAssertEqual(host.model.reachedTop, 3, "the third")
    }
}

// MARK: - The end followed
extension ScrollEngineBehaviourTests {
    /// the row as a picture or a link preview leaves it once loaded: much taller than it was drawn
    private func grown(_ index: Int) -> TackyMessage {
        var fields = ScrollEngineFixtures.message(index: index).raw.objectValue
        fields["content"] = ["type": "text", "body": .string(String(repeating: "a picture's worth of words, ", count: 30))]
        return TackyMessage(.object(fields))
    }

    func testTheLastRowGrowingAtTheEndKeepsTheEnd() {
        let host = open(count: 40)
        var messages = ScrollEngineFixtures.messages(count: 40)
        let before = host.visibleRows().last?.frame.height ?? 0
        messages[39] = grown(39)
        patch(host, messages, 39)
        host.pump(0.05)
        XCTAssertGreaterThan(host.visibleRows().last?.frame.height ?? 0, before + 100)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        XCTAssertEqual(host.model.atBottom, true)
    }

    func testARowLandingAfterTheLastGrewIsFollowed() {
        let host = open(count: 40)
        var messages = ScrollEngineFixtures.messages(count: 40)
        messages[39] = grown(39)
        patch(host, messages, 39)
        append(host, &messages, index: 40)
        host.pump(0.05)
        XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
        host.pump(until: { host.model.atBottom })
        XCTAssertEqual(host.model.atBottom, true, "no button to the latest")
    }

    /// a tall newest row moved to the server's stamp (a picture or a link preview sent) is another row, estimated
    /// short again: the end is kept, and the next row lands under it and is followed
    func testATallLastRowMovedToAnotherStampKeepsTheEnd() {
        let host = open(count: 40)
        var messages = ScrollEngineFixtures.messages(count: 40)
        messages.append(grown(40))
        host.model.items = ChatScreenLayout.buildItems(messages)
        host.pump(0.05)
        var fields = messages[40].raw.objectValue
        fields["timestamp"] = .number(Double(ScrollEngineFixtures.base + 40 * ScrollEngineFixtures.minute + 1))
        messages[40] = TackyMessage(.object(fields))
        host.model.items = ChatScreenLayout.buildItems(messages)
        host.pump(0.05)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1, host.geometry)
        append(host, &messages, index: 41)
        host.pump(0.05)
        XCTAssertEqual(host.collectionView.numberOfItems(inSection: 0), host.model.items.count, "not held back")
        XCTAssertTrue(host.isAtBottom, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1, host.geometry)
        host.pump(until: { host.model.atBottom })
        XCTAssertEqual(host.model.atBottom, true, "no button to the latest")
    }

    /// an own send goes to the newest row before the row is back from the engine: the row lands under the
    /// scroll on its way or after it, and is followed
    func testAnOwnSendFromUpInTheHistoryEndsAtTheNewRow() {
        let host = open(count: 100)
        var messages = ScrollEngineFixtures.messages(count: 100)
        host.collectionView.contentOffset.y -= 2000
        host.pump(0.05)
        messages[99] = grown(99)
        patch(host, messages, 99)
        host.model.scroll(.scrollToBottom(animated: true))
        host.pump(0.03)
        append(host, &messages, index: 100)
        host.pump(until: { !host.collectionView.isScrollAnimating && host.isAtBottom && host.visibleRows().last?.id == host.model.items.last?.id })
        host.pump(0.1)
        XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1, host.geometry)
        host.pump(until: { host.model.atBottom })
        XCTAssertEqual(host.model.atBottom, true)
    }

    func testAReaderUpInTheHistoryIsNotMovedByTheLastRowGrowingOrARowLanding() throws {
        let host = open(count: 100)
        var messages = ScrollEngineFixtures.messages(count: 100)
        host.collectionView.contentOffset.y -= 1500
        host.pump(0.05)
        let anchor = try XCTUnwrap(host.visibleRows().first)
        let anchorY = host.screenY(of: anchor.id)
        messages[99] = grown(99)
        patch(host, messages, 99)
        XCTAssertEqual(host.screenY(of: anchor.id), anchorY)
        append(host, &messages, index: 100)
        XCTAssertEqual(host.screenY(of: anchor.id), anchorY)
        XCTAssertFalse(host.isAtBottom)
    }
}

extension ScrollEngineBehaviourTests {
    /// the opening's landing on the new messages line with the rows under it not measured yet: they are measured
    /// where the list stands before the line's place is taken from them, else their estimates put it at the end
    func testALandingOverRowsNotMeasuredYetPutsTheLineAtTheTop() {
        let host = open(count: 40)
        // the longest body each, so their estimates from the rows measured so far fall short
        let messages = ScrollEngineFixtures.messages(count: 40) + stride(from: 43, to: 123, by: 10).map { ScrollEngineFixtures.message(index: $0) }
        host.model.items = ChatScreenLayout.buildItems(messages, firstUnread: messages[40].timestamp)
        host.model.scroll(.scrollToItem(id: ChatScreenItem.newMessagesID, position: .top, animated: false))
        host.pump(0.3)
        XCTAssertFalse(host.isAtBottom, host.geometry)
        XCTAssertEqual(host.screenY(of: ChatScreenItem.newMessagesID) ?? 0, host.collectionView.adjustedContentInset.top, accuracy: 1, host.geometry)
    }

    /// a strip up under the bar before the first page is in
    func testTheBarGrowingOverAnEmptyListLetsTheRowsIn() {
        let host = ScrollEngineHost()
        self.host = host
        host.pump(0.1)
        host.model.insets.top += 22
        host.pump(0.02)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 4))
        host.pump(0.5)
        XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id, host.geometry)
        XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1)
    }
}

extension ScrollEngineBehaviourTests {
    /// a column dragged beside the list: a width at every step
    func testAListDraggedNarrowerStandsAsOneOpenedSo() {
        for atEnd in [true, false] {
            let host = open(count: 100)
            defer { host.close() }
            if !atEnd {
                host.collectionView.contentOffset.y -= 1500
                host.pump(0.2)
            }
            let first = host.visibleRows().first { (host.screenY(of: $0.id) ?? 0) >= host.model.insets.top }?.id
            let place = first.flatMap { host.screenY(of: $0) } ?? 0
            for width in stride(from: 384, through: 300, by: -6) {
                host.window.frame.size.width = CGFloat(width)
                host.turn()
            }
            host.pump(0.3)
            if atEnd {
                XCTAssertEqual(lastRowOverhang(host), 0, accuracy: 1, host.geometry)
            } else {
                XCTAssertEqual(first.flatMap { host.screenY(of: $0) } ?? 0, place, accuracy: 1, "the reader keeps their place")
            }
            let fresh = open(count: 100, width: 300)
            if !atEnd {
                fresh.collectionView.contentOffset.y = host.collectionView.contentOffset.y
                fresh.pump(0.2)
                if let first { fresh.model.scroll(.scrollToItem(id: first, position: .center, animated: false)) }
                fresh.pump(0.3)
            }
            let heights = Dictionary(uniqueKeysWithValues: fresh.visibleRows().map { ($0.id, $0.frame.height) })
            let shared = host.visibleRows().filter { heights[$0.id] != nil }
            XCTAssertGreaterThan(shared.count, 3)
            for row in shared { XCTAssertEqual(row.frame.height, heights[row.id] ?? 0, accuracy: 1) }
        }
    }
}
