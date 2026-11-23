import XCTest
@testable import AnotherIM

// a window dragged narrower changes the width every frame: the rows are measured again once, when it stops
@MainActor
final class ScrollEngineResizeTests: XCTestCase {
    private var host: ScrollEngineHost?

    override func tearDown() async throws {
        host?.close()
        host = nil
        try await super.tearDown()
    }

    func testAWindowBeingResizedMeasuresTheRowsOnceItStops() {
        let host = ScrollEngineHost(width: 390)
        self.host = host
        host.pump(0.1)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 100))
        host.pump(0.2)

        host.window.frame.size.width = 380
        host.pump(0.1)
        let first = host.visibleRows()
        for width in stride(from: 370, through: 320, by: -10) {
            host.window.frame.size.width = CGFloat(width)
            host.pump(0.02)
        }
        let during = host.visibleRows()
        let both = during.compactMap { row in first.first { $0.id == row.id }.map { (before: $0.frame.height, now: row.frame.height) } }
        XCTAssertFalse(both.isEmpty)
        XCTAssertTrue(both.allSatisfy { abs($0.before - $0.now) < 0.5 }, "not measured again while the width keeps changing: \(both)")

        host.pump(0.3)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        let after = host.visibleRows()
        XCTAssertTrue(after.allSatisfy { $0.frame.width == 320 })
        let grown = after.filter { row in first.contains { $0.id == row.id && $0.frame.height + 10 < row.frame.height } }
        XCTAssertFalse(grown.isEmpty, "\(first.map(\.frame.height)) -> \(after.map(\.frame.height))")
    }
}
