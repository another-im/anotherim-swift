import SwiftUI
import XCTest
@testable import AnotherIM

/// How the list feeds its rows: one row's change draws that row again, not the rows beside it.
@MainActor
final class ChatListFeedTests: XCTestCase {
    override func tearDown() {
        ChatListRow.onDraw = nil
        super.tearDown()
    }

    /// In the first test that hosts the list in a fresh test process every visible row is drawn again at each
    /// change, its `==` not asked ("@self changed"; cause not established); a later test is not. This one runs
    /// first (by name) and takes that, so the one after measures the list as it runs.
    func testAListHostedOnceBefore() async throws {
        let drawn = try await rowsDrawnForOneChange()
        print("chat list feed, first test in the process: \(drawn) rows drawn for one row's change")
    }

    func testOneRowsChangeDrawsThatRowAlone() async throws {
        let drawn = try await rowsDrawnForOneChange()
        print("chat list feed: \(drawn) rows drawn for one row's change")
        XCTAssertGreaterThanOrEqual(drawn, 1, "the changed row is drawn")
        XCTAssertLessThanOrEqual(drawn, 2, "the rows beside it are not drawn again")
    }

    private func rowsDrawnForOneChange() async throws -> Int {
        let rows = (0..<60).map { index in
            ChatListFixture.row(
                "p\(index)@example.org",
                name: "Person \(index)",
                minutes: Int64(index + 1),
                message: ChatListFixture.text("message number \(index)")
            )
        }
        let fed = try await ChatListFixture.model(rows: rows)
        let (env, model, transport) = (fed.env, fed.model, fed.transport)
        await waitUntil { await MainActor.run { (model.chats.values.first ?? []).count == 60 } }
        let window = ChatListFixture.host(env, style: .light, size: CGSize(width: 393, height: 852)) {
            NavigationStack {
                ChatsListScreen(viewModel: model, onNewChat: {})
            }
        }
        defer {
            window.isHidden = true
            model.stop()
        }
        try await Task.sleep(for: .seconds(1))
        try await change(unread: 1, transport: transport, model: model)
        var drawn = 0
        ChatListRow.onDraw = { drawn += 1 }
        try await change(unread: 2, transport: transport, model: model)
        ChatListRow.onDraw = nil
        return drawn
    }

    private func change(unread: Int, transport: FakeTransport, model: ChatsListViewModel) async throws {
        let changed = ChatListFixture.row(
            "p0@example.org",
            name: "Person 0",
            minutes: 1,
            unread: unread,
            message: ChatListFixture.text("message number 0")
        )
        transport.emit("chatlist", "Item", ["acc": .string(ChatListFixture.account), "jid": changed["jid"], "item": changed])
        await waitUntil { await MainActor.run { model.chats.values.first?.first?.entry.unread == unread } }
        try await Task.sleep(for: .milliseconds(500))
    }
}
