import SwiftUI
import XCTest
@testable import AnotherIM

/// The wide window's columns: what a drag may make of them, and what a window leaves them.
@MainActor
final class PaneWidthsTests: XCTestCase {
    private let rail = SharedStyle.Rail.width

    private func widths(_ window: CGFloat, list: CGFloat = 320, panel: CGFloat = 320, open: Bool = false) -> PaneWidths {
        PaneWidths(window: window, list: list, panel: panel, showsPanel: open)
    }

    /// the rail, the two columns, the three rules and a chat of `chat`
    private func window(chat: CGFloat, list: CGFloat = 320, panel: CGFloat = 320) -> CGFloat {
        rail + list + chat + panel + 3
    }

    func testTheNarrowestWideWindowIsAsItWas() {
        let narrow = widths(MainScreen.wideWidth, list: 480)
        XCTAssertEqual(narrow.list, 320)
        XCTAssertEqual(narrow.listRange, 260 ... 320)
        XCTAssertFalse(narrow.panelFits)
        XCTAssertEqual(narrow.panel, 320, "over the chat")
    }

    func testTheListKeepsToItsEndsAndLeavesTheChatItsRoom() {
        XCTAssertEqual(widths(2000, list: 100).list, 260)
        XCTAssertEqual(widths(2000, list: 900).list, 480)
        XCTAssertEqual(widths(rail + 400 + 440 + 2, list: 480).list, 400)
    }

    func testThePanelStandsBesideTheChatDownToItsLeast() {
        XCTAssertEqual(widths(window(chat: 440), open: true).panel, 320)
        let least = window(chat: 440, panel: 260)
        XCTAssertTrue(widths(least, open: true).panelFits)
        XCTAssertEqual(widths(least, open: true).panel, 260)
        XCTAssertFalse(widths(least - 1, open: true).panelFits)
    }

    func testNeitherColumnIsDraggedOverTheChatsLeast() {
        let open = widths(window(chat: 500), open: true)
        XCTAssertEqual(open.listRange.upperBound, 380)
        XCTAssertEqual(open.panelRange.upperBound, 380)
        XCTAssertEqual(widths(window(chat: 500), list: 380, open: true).panel, 320)
        XCTAssertEqual(widths(window(chat: 500), panel: 380, open: true).list, 320)
        XCTAssertEqual(widths(window(chat: 500)).listRange.upperBound, 480, "the panel is shut")
    }

    func testTheWindowIsAskedForNoMoreThanTheStandardPanel() {
        let window = widths(1100)
        XCTAssertEqual(window.windowLeast(panel: 320), rail + 320 + 440 + 320 + 3)
        XCTAssertEqual(window.windowLeast(panel: 600), window.windowLeast(panel: 320))
        XCTAssertEqual(window.windowLeast(panel: 260), window.windowLeast(panel: 320) - 60)
        XCTAssertEqual(widths(2000, list: 400).windowLeast(panel: 320), window.windowLeast(panel: 320) + 80)
    }

    func testADragStopsAtTheEnds() {
        XCTAssertEqual(PaneDivider.width(320, moved: 40.4, in: 260 ... 480), 360)
        XCTAssertEqual(PaneDivider.width(320, moved: -400, in: 260 ... 480), 260)
        XCTAssertEqual(PaneDivider.width(320, moved: 400, in: 260 ... 480), 480)
    }

    func testTheCardsActionsCutNoWordWhileTheyFit() {
        XCTAssertEqual(KitActionTiles.widths([44, 60, 70, 44], in: 320), [80, 80, 80, 80])
        XCTAssertEqual(KitActionTiles.widths([44, 60, 70, 44], in: 240), [55, 60, 70, 55])
        XCTAssertEqual(KitActionTiles.widths([44], in: 100), [100])
    }

    /// a column in a window, as wide as `column` says, with a tab in it
    private func show(_ column: Column) throws -> UIWindow {
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: ColumnHost(column: column))
        window.isHidden = false
        settle(window)
        return window
    }

    private func settle(_ window: UIWindow) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
        window.layoutIfNeeded()
    }

    /// two stacks with the line between them at 320
    private func showColumns() throws -> Dragged {
        let window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: 1000, height: 600)
        let root = UIViewController()
        window.rootViewController = root
        window.isHidden = false
        let stacks = [CGRect(x: 0, y: 0, width: 320, height: 600), CGRect(x: 321, y: 0, width: 679, height: 600)].map { frame in
            let stack = UINavigationController(rootViewController: UIViewController())
            root.addChild(stack)
            let holder = UIView(frame: frame)
            root.view.addSubview(holder)
            holder.addSubview(stack.view)
            return holder
        }
        let host = UIView(frame: CGRect(x: 320, y: 0, width: 1, height: 600))
        root.view.addSubview(host)
        addTeardownBlock { @MainActor in window.isHidden = true }
        let drag = PaneDrag()
        drag.host = host
        return Dragged(drag: drag, list: stacks[0], chat: stacks[1], host: host)
    }

    func testTheLineGoesAtOnceAndTheColumnsFollowOneAFrame() throws {
        let shown = try showColumns()
        let (drag, host) = (shown.drag, shown.host)
        drag.move(40, to: 360, grounds: .init(leading: .red, trailing: .blue))
        XCTAssertEqual(host.subviews.last?.frame.minX, 40)
        XCTAssertEqual([shown.list.frame.maxX, shown.chat.frame.minX], [320, 321])
        XCTAssertEqual(host.subviews.map(\.frame.width), [0, 40, 1], "the list's ground up to the line")
        drag.layNext()
        XCTAssertEqual([shown.list.frame.maxX, shown.chat.frame.minX], [320, 361])
        XCTAssertEqual(shown.chat.frame.maxX, 1000)
        drag.layNext()
        XCTAssertEqual([shown.list.frame.maxX, shown.chat.frame.minX], [360, 361])
        XCTAssertEqual(host.subviews.map(\.frame.width), [0, 0, 1])
    }

    func testNeitherColumnWaitsForTheOther() throws {
        let shown = try showColumns()
        let drag = shown.drag
        for step in 1 ... 4 {
            drag.move(CGFloat(step) * -10, to: 320 - CGFloat(step) * 10, grounds: .init(leading: .red, trailing: .blue))
            drag.layNext()
        }
        XCTAssertEqual(shown.chat.frame.minX, 291)
        XCTAssertEqual(shown.list.frame.maxX, 280)
    }

    func testADragOverLeavesTheColumnsAsTheyWereLaidOut() throws {
        let shown = try showColumns()
        let (drag, host) = (shown.drag, shown.host)
        drag.move(-50, to: 270, grounds: .init(leading: .red, trailing: .blue))
        drag.layNext()
        XCTAssertEqual(drag.width, 270)
        drag.end()
        XCTAssertNil(drag.width)
        XCTAssertEqual([shown.list.frame.maxX, shown.chat.frame.minX], [320, 321])
        XCTAssertTrue(host.subviews.isEmpty)
    }

    func testATabGoneFromSightKeepsItsWidthTillItIsBack() throws {
        let column = Column()
        let window = try show(column)
        XCTAssertEqual(column.probe.bounds.width, 320)
        column.isTabShown = false
        settle(window)
        column.width = 400
        settle(window)
        XCTAssertEqual(column.probe.bounds.width, 320)
        column.isTabShown = true
        settle(window)
        XCTAssertEqual(column.probe.bounds.width, 400)
    }
}

private struct Dragged {
    let drag: PaneDrag
    let list: UIView
    let chat: UIView
    let host: UIView
}

@MainActor @Observable private final class Column {
    var width: CGFloat = 320
    var isTabShown = true
    @ObservationIgnored let probe = UIView()
}

private struct ColumnHost: View {
    let column: Column

    var body: some View {
        SizeWhileShown(isShown: column.isTabShown) { Probe(view: column.probe) }
            .frame(width: column.width)
    }
}

private struct Probe: UIViewRepresentable {
    let view: UIView

    func makeUIView(context _: Context) -> UIView {
        view
    }

    func updateUIView(_: UIView, context _: Context) {}
}
