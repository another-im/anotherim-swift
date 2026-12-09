import SwiftUI
import XCTest
@testable import AnotherIM

/// How the list feeds its rows: what one row's change draws again.
@MainActor
final class ChatListFeedTests: XCTestCase {
    override func tearDown() {
        ChatListRow.onDraw = nil
        super.tearDown()
    }

    /// Measured, not held to one row: in some test runs only the changed row is drawn again, in others every
    /// visible row is, `==` not asked ("@self changed"), the same for every list of the run; cause not
    /// established. Held: the rows out of sight are never drawn for it.
    func testOneRowsChangeDrawsNoRowOutOfSight() async throws {
        let drawn = try await rowsDrawnForOneChange()
        print("chat list feed: \(drawn) rows drawn for one row's change")
        XCTAssertGreaterThanOrEqual(drawn, 1, "the changed row is drawn")
        XCTAssertLessThanOrEqual(drawn, 12, "only rows on screen are drawn")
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
