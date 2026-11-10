import Foundation
import XCTest
@testable import AnotherIM

private func row(_ timestamp: Int64, id: String, body: String = "words", fields: [String: JSONValue] = [:]) -> TackyMessage {
    var all: [String: JSONValue] = ["timestamp": .number(Double(timestamp)), "id": .string(id), "content": ["type": "text", "body": .string(body)]]
    all.merge(fields) { $1 }
    return TackyMessage(.object(all))
}

/// Messages picked out in the open chat (ChatSelection.swift, the twin of
/// anotherim-js state/selection.ts and chat-view.ts `#selectionActions`):
/// what is picked, what the bar offers for it, and the frames its Delete and
/// Forward send.
@MainActor
final class ChatSelectionTests: XCTestCase {
    private let account = "me@example.org"
    private let chat = "ann@example.org"

    // MARK: - Picking

    func testSelectPicksATapTogglesAndTheLastUnpickedLeavesTheMode() {
        let selection = ChatSelectionModel()
        XCTAssertFalse(selection.isActive)
        selection.toggle(row(1, id: "a"))
        selection.toggle(row(2, id: "b"))
        XCTAssertTrue(selection.isActive)
        XCTAssertEqual(selection.count, 2)
        XCTAssertTrue(selection.contains(row(1, id: "a")))
        selection.toggle(row(1, id: "a"))
        selection.toggle(row(2, id: "b"))
        XCTAssertFalse(selection.isActive)
    }

    func testACallsLineIsNeverPicked() {
        let selection = ChatSelectionModel()
        selection.toggle(TackyMessage(["timestamp": 1, "id": "c", "content": ["type": "call"]]))
        XCTAssertFalse(selection.isActive)
    }

    func testThePickedComeOldestFirstAsTheWindowHasThemNow() {
        let selection = ChatSelectionModel()
        selection.toggle(row(2, id: "b", body: "second"))
        selection.toggle(row(1, id: "a", body: "first"))
        let window = [row(1, id: "a", body: "first, edited"), row(3, id: "c")]
        XCTAssertEqual(selection.messages(in: window).map(\.body), ["first, edited", "second"])
        XCTAssertEqual(ChatSelectionModel.copyText(selection.messages(in: window)), "first, edited\nsecond")
    }

    func testCopyEndsTheSelection() {
        let selection = ChatSelectionModel()
        selection.toggle(row(1, id: "a"))
        selection.copy(selection.messages(in: []))
        XCTAssertFalse(selection.isActive)
    }

    // MARK: - The bar's actions

    private func actions(_ messages: [TackyMessage], retractable: Set<String> = [], failed: Set<String> = []) -> ChatSelectionActions {
        ChatSelectionActions(
            messages,
            canReply: { !$0.retracted },
            canForward: { !$0.retracted },
            canDeleteForMe: { !$0.rowID.isEmpty },
            canRetract: { retractable.contains($0.rowID) },
            canRetry: { failed.contains($0.rowID) }
        )
    }

    func testReplyAndRetryAreForOneMessageOnly() {
        let one = actions([row(1, id: "a")], failed: ["a"])
        XCTAssertTrue(one.reply)
        XCTAssertTrue(one.retry)
        let two = actions([row(1, id: "a"), row(2, id: "b")], failed: ["a", "b"])
        XCTAssertFalse(two.reply)
        XCTAssertFalse(two.retry)
        XCTAssertTrue(two.forward)
        XCTAssertTrue(two.copy)
    }

    func testAnActionIsOfferedOnlyWhenEveryPickedMessageAllowsIt() {
        let tombstone = row(2, id: "b", fields: ["retracted": true])
        let mixed = actions([row(1, id: "a"), tombstone], retractable: ["a"])
        XCTAssertFalse(mixed.forward)
        XCTAssertFalse(mixed.copy)
        XCTAssertTrue(mixed.deleteForMe)
        XCTAssertFalse(mixed.deleteForEveryone)
        XCTAssertTrue(mixed.delete)

        let ours = actions([row(1, id: "a"), row(2, id: "b")], retractable: ["a", "b"])
        XCTAssertTrue(ours.deleteForEveryone)
        XCTAssertEqual(actions([]), ChatSelectionActions([], canReply: { _ in true }, canForward: { _ in true }, canDeleteForMe: { _ in true }, canRetract: { _ in true }, canRetry: { _ in true }))
        XCTAssertFalse(actions([]).delete)
    }

    // MARK: - The rows

    func testTheRowsCarryTheCheckCircleAndThePin() {
        let items = ChatScreenLayout.buildItems([row(1, id: "a"), row(2, id: "b")], isGroupChat: false, highlightedTimestamp: nil)
        let selection = ChatSelectionModel()
        // Nothing pinned or picked: the rows as they were.
        XCTAssertEqual(ChatRowMarks.apply(to: items, pinned: [], selection: selection), items)

        selection.toggle(row(2, id: "b"))
        let marked = ChatRowMarks.apply(to: items, pinned: [.id("a")], selection: selection)
        let configs = marked.compactMap { item -> ChatMessageContainerItem.Config? in
            if case .message(let container) = item { return container.config }
            return nil
        }
        XCTAssertEqual(configs.map(\.isPinned), [true, false])
        XCTAssertEqual(configs.map(\.selection), [.unpicked, .picked])
    }

    // MARK: - Frames

    private func viewModel() async throws -> (ChatViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "blocking list", "chats pinned_messages": return []
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return (ChatViewModel(appEnv: env, owner: try BareJID(account), peer: try BareJID(chat)), transport)
    }

    func testDeleteForMeSendsOneDeleteWithEveryId() async throws {
        let (model, transport) = try await viewModel()
        model.deleteForMe([row(1, id: "a"), row(2, id: "b")])
        await waitUntil { transport.last("message", "delete") != nil }
        XCTAssertEqual(transport.calls("message", "delete").count, 1)
        XCTAssertEqual(transport.last("message", "delete")?.args["ids"], ["a", "b"])
    }

    func testForwardSendsThePickedOldestFirstToEachChat() async throws {
        let (model, transport) = try await viewModel()
        model.forward([row(2, id: "b"), row(1, id: "a")], to: ["x@example.org", "y@example.org"])
        await waitUntil { transport.calls("message", "forward").count == 4 }
        let sent = transport.calls("message", "forward").map { "\($0.args["to"].stringValue) \($0.args["timestamp"].int64Value)" }
        XCTAssertEqual(sent, ["x@example.org 1", "x@example.org 2", "y@example.org 1", "y@example.org 2"])
    }
}
