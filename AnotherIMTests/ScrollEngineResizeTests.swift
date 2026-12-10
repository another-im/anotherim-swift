import SwiftUI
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

// a row whose width changed keeps its view and its state: a picture already drawn does not go back to its placeholder
@MainActor
final class ScrollEngineResizeKeepsRowsTests: XCTestCase {
    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testARowKeepsItsStateAcrossAWidthChange() {
        let births = RowBirths()
        let items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 40))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 700, height: 800))
        self.window = window
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: ScrollEngineListView(items: items) { item in
            BornRow(id: item.id, births: births)
        }.ignoresSafeArea())
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        let before = births.latest
        XCTAssertFalse(before.isEmpty)

        window.frame.size.width = 420
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.6))
        let kept = before.filter { births.latest[$0.key] != nil }
        XCTAssertFalse(kept.isEmpty)
        XCTAssertTrue(kept.allSatisfy { births.latest[$0.key] == $0.value }, "rows made anew by a width change")
    }
}

@MainActor
private final class RowBirths {
    var latest: [String: UUID] = [:]
}

private struct BornRow: View {
    let id: String
    let births: RowBirths
    @State private var born = UUID()

    var body: some View {
        Text(id)
            .frame(maxWidth: .infinity, minHeight: 60)
            .onAppear { births.latest[id] = born }
    }
}
