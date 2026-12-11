import SwiftUI
import UIKit
import XCTest
@testable import AnotherIM

/// What the chat list costs the main thread, with the real engine and the
/// real rows in a window: live messages streaming into an open chat, a
/// status and a reaction per row, a long chat opened, older pages
/// prepended, a long chat scrolled through. Each scenario is reported as
/// main-thread CPU time (`mainThreadCPUTime`), the number that matters on
/// a phone, and only loosely bounded: the point is the printed table.
@MainActor
final class ScrollEnginePerfTests: XCTestCase {
    private var host: ScrollEngineHost?

    // The async tearDown runs on the main actor, where the host lives.
    override func tearDown() async throws {
        host?.close()
        host = nil
        try await super.tearDown()
    }

    private func report(_ scenario: String, _ cpu: TimeInterval, per: Int? = nil) {
        let each = per.map { String(format: " (%.2f ms each)", cpu * 1000 / Double($0)) } ?? ""
        let line = String(format: "SCROLLENGINE-PERF %@: %.1f ms main-thread CPU%@", scenario, cpu * 1000, each)
        print(line)
        add(XCTAttachment(string: line))
    }

    /// A chat of `count` rows, opened as the screen opens one: the list
    /// laid out empty first, the page landing after.
    private func open(count: Int, width: CGFloat = 390) -> ScrollEngineHost {
        let host = ScrollEngineHost(width: width)
        self.host = host
        host.pump(0.2)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: count))
        host.pump(0.5)
        return host
    }

    /// 300 messages land one by one in an open chat that is read at the
    /// bottom, each as the view model hands them over (`appendLast`).
    func testLiveAppends() {
        let host = open(count: 50)
        var messages = ScrollEngineFixtures.messages(count: 50)
        XCTAssertTrue(host.isAtBottom, host.geometry)
        let start = mainThreadCPUTime()
        for index in 50 ..< 350 {
            messages.append(ScrollEngineFixtures.message(index: index))
            var rows = host.model.items
            if !ChatScreenLayout.appendLast(of: messages, to: &rows, isGroupChat: false, highlightedTimestamp: nil) {
                rows = ChatScreenLayout.buildItems(messages)
            }
            host.model.items = rows
            host.turn()
        }
        host.pump(0.1)
        report("300 live appends", mainThreadCPUTime() - start, per: 300)
        XCTAssertTrue(host.isAtBottom, "the list sticks to the newest row: \(host.geometry)")
        XCTAssertEqual(host.visibleRows().last?.id, host.model.items.last?.id)
    }

    /// The same 300 messages landing ten to a turn of the loop (a catch-up
    /// after a reconnect): the list draws each turn's rows in one update.
    func testLiveAppendsInBursts() {
        let host = open(count: 50)
        var messages = ScrollEngineFixtures.messages(count: 50)
        let start = mainThreadCPUTime()
        for index in 50 ..< 350 {
            messages.append(ScrollEngineFixtures.message(index: index))
            var rows = host.model.items
            if !ChatScreenLayout.appendLast(of: messages, to: &rows, isGroupChat: false, highlightedTimestamp: nil) {
                rows = ChatScreenLayout.buildItems(messages)
            }
            host.model.items = rows
            if index % 10 == 9 { host.turn() }
        }
        host.pump(0.1)
        report("300 live appends, 10 a turn", mainThreadCPUTime() - start, per: 300)
        XCTAssertTrue(host.isAtBottom, "the list sticks to the newest row: \(host.geometry)")
    }

    /// 300 status changes then 300 reaction changes, each a row patched in
    /// place: the newest rows (on screen) and rows far above (not).
    func testStatusAndReactionUpdates() {
        let host = open(count: 300)
        var messages = ScrollEngineFixtures.messages(count: 300)
        let start = mainThreadCPUTime()
        for step in 0 ..< 300 {
            let index = step % 2 == 0 ? 299 - (step / 2) % 4 : (step * 7) % 250
            messages[index] = ScrollEngineFixtures.message(index: index, status: ["sent", "delivered", "read"][step % 3])
            patch(host, messages, index)
        }
        let statuses = mainThreadCPUTime() - start
        report("300 status updates", statuses, per: 300)
        let reactionsStart = mainThreadCPUTime()
        for step in 0 ..< 300 {
            let index = step % 2 == 0 ? 299 - (step / 2) % 4 : (step * 7) % 250
            messages[index] = ScrollEngineFixtures.message(index: index, reactions: ["👍": step % 3 + 1])
            patch(host, messages, index)
        }
        report("300 reaction updates", mainThreadCPUTime() - reactionsStart, per: 300)
        XCTAssertTrue(host.isAtBottom, "patches never move the list: \(host.geometry)")
    }

    private func patch(_ host: ScrollEngineHost, _ messages: [TackyMessage], _ index: Int) {
        var rows = host.model.items
        let timestamp = messages[index].timestamp
        guard let at = rows.firstIndex(where: { $0.rowTimestamp == timestamp }) else { return XCTFail("row \(index) not drawn") }
        rows[at] = ChatScreenLayout.item(at: index, in: messages, isGroupChat: false, highlightedTimestamp: nil)
        host.model.items = rows
        host.turn()
    }

    /// A chat of 1,000 rows opened from nothing, shown at its newest row.
    func testOpenLongChat() {
        let host = ScrollEngineHost()
        self.host = host
        host.pump(0.2)
        let items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 1000))
        let start = mainThreadCPUTime()
        host.model.items = items
        host.pump(0.3)
        report("open a 1,000-row chat", mainThreadCPUTime() - start)
        XCTAssertTrue(host.isAtBottom, "a chat opens at its newest row")
        XCTAssertEqual(host.visibleRows().last?.id, items.last?.id)
    }

    /// Five older pages of 50 prepended to a reader at the top of the window.
    func testPrependPages() {
        let host = open(count: 50)
        host.scrollToTop()
        host.pump(0.2)
        var first = 0
        let start = mainThreadCPUTime()
        for _ in 0 ..< 5 {
            // The first message in view: the separator over it moves up with the page.
            let anchor = host.visibleRows().first { $0.id.hasPrefix("m:") }.map { ($0.id, host.screenY(of: $0.id) ?? 0) }
            first -= 50
            host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 50 - first, from: first))
            host.turn()
            host.pump(0.02)
            if let anchor, let after = host.screenY(of: anchor.0) {
                XCTAssertEqual(after, anchor.1, accuracy: 1, "the row read stays where it was")
            }
        }
        host.pump(0.1)
        report("prepend 5 pages of 50", mainThreadCPUTime() - start, per: 5)
    }

    /// A 1,000-row chat scrolled from its top to its bottom, half a screen
    /// per step, every step laid out.
    func testScrollLongChat() {
        let host = open(count: 1000)
        host.scrollToTop()
        host.pump(0.3)
        let view = host.collectionView
        let step = view.bounds.height / 2
        var steps = 0
        let start = mainThreadCPUTime()
        while !host.isAtBottom, steps < 2000 {
            view.contentOffset.y += step
            view.layoutIfNeeded()
            host.turn()
            steps += 1
        }
        report("scroll 1,000 rows top to bottom (\(steps) steps)", mainThreadCPUTime() - start, per: steps)
        XCTAssertTrue(host.isAtBottom)
    }
}

/// What one row costs on its own: a hosting cell configured with it and
/// measured, as the list does for every row that comes on screen. The
/// floor under every scenario above.
@MainActor
final class ScrollEngineRowCostTests: XCTestCase {
    func testRowConfigureAndMeasure() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let owner = try BareJID("me@example.org")
        let peer = try BareJID("ann@example.org")
        let items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 120)).compactMap { item -> ChatMessageContainerItem? in
            guard case .message(let container) = item else { return nil }
            return container
        }
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        let cell = UICollectionViewCell(frame: CGRect(x: 0, y: 0, width: 390, height: 44))
        window.addSubview(cell)
        let target = CGSize(width: 390, height: UIView.layoutFittingCompressedSize.height)

        func measure(_ name: String, rows: [ChatMessageContainerItem]? = nil, _ content: @escaping (ChatMessageContainerItem) -> AnyView) {
            let items = rows ?? items
            var heights: CGFloat = 0
            // One warm-up, so the first row's one-off setup is not counted.
            cell.contentConfiguration = UIHostingConfiguration { content(items[0]) }.margins(.all, 0)
            _ = cell.contentView.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
            let start = mainThreadCPUTime()
            for item in items.dropFirst() {
                cell.contentConfiguration = UIHostingConfiguration { content(item) }.margins(.all, 0)
                heights += cell.contentView.systemLayoutSizeFitting(target, withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            }
            let cpu = mainThreadCPUTime() - start
            let line = String(format: "SCROLLENGINE-PERF row %@: %.2f ms each (configure + measure, %d rows, mean height %.0f)", name, cpu * 1000 / Double(items.count - 1), items.count - 1, heights / CGFloat(items.count - 1))
            print(line)
            add(XCTAttachment(string: line))
        }

        measure("ChatMessageRow") { container in
            AnyView(ChatMessageRow(
                container: container,
                context: ChatRowContext(
                    avatars: env.avatars,
                    owner: owner,
                    chat: peer,
                    canReply: { _ in true },
                    canReact: { _ in true }
                )
            ))
        }
        let files = ChatScreenLayout.buildItems(ScrollEngineFixtures.messagesWithFiles(count: 60)).compactMap { item -> ChatMessageContainerItem? in
            guard case .message(let container) = item else { return nil }
            return container
        }
        measure("ChatMessageRow with files", rows: files) { container in
            AnyView(ChatMessageRow(
                container: container,
                context: ChatRowContext(avatars: env.avatars, owner: owner, chat: peer, canReply: { _ in true }, canReact: { _ in true })
            ).environmentObject(env))
        }
        measure("plain Text") { container in
            AnyView(Text(container.message.body).padding(SharedStyle.Space.x12).frame(maxWidth: .infinity, alignment: .leading))
        }
    }
}
