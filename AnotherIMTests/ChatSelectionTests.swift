import Foundation
import XCTest
@testable import AnotherIM

private func row(_ timestamp: Int64, id: String, body: String = "words", fields: [String: JSONValue] = [:]) -> TackyMessage {
    var all: [String: JSONValue] = ["timestamp": .number(Double(timestamp)), "id": .string(id), "content": ["type": "text", "body": .string(body)]]
    all.merge(fields) { $1 }
    return TackyMessage(.object(all))
}

private func configs(_ items: [ChatScreenItem]) -> [ChatMessageContainerItem.Config] {
    items.compactMap { item -> ChatMessageContainerItem.Config? in
        if case .message(let container) = item { return container.config }
        return nil
    }
}

private func sameStorage(_ lhs: [ChatScreenItem], _ rhs: [ChatScreenItem]) -> Bool {
    lhs.withUnsafeBufferPointer { left in rhs.withUnsafeBufferPointer { left.baseAddress == $0.baseAddress } }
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

    func testACallsLineIsPickedAndCopySkipsIt() {
        let selection = ChatSelectionModel()
        let call = TackyMessage(["timestamp": 1, "id": "c", "content": ["type": "call", "body": "call"]])
        selection.toggle(call)
        XCTAssertTrue(selection.isActive)
        XCTAssertEqual(ChatSelectionModel.copyText([call, row(2, id: "a", body: "words")]), "words")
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
        // Nothing pinned or picked: the rows as they were.
        XCTAssertEqual(ChatRowMarks.apply(to: items, pinned: [], picked: nil), items)

        let marked = ChatRowMarks.apply(to: items, pinned: [.id("a")], picked: [.id("b")])
        XCTAssertEqual(configs(marked).map(\.isPinned), [true, false])
        XCTAssertEqual(configs(marked).map(\.selection), [.unpicked, .picked])
    }

    func testARowReadAgainStaysMarkedOnceItsOwnMarkIsGone() {
        let again = ChatScreenLayout.buildItems(
            [row(1, id: "a", fields: ["unread_again": "late"]), row(2, id: "b")], isGroupChat: false, highlightedTimestamp: nil
        )
        XCTAssertEqual(configs(ChatRowMarks.apply(to: again, pinned: [], picked: nil, seenEdited: ["a"])).map(\.staysEdited), [false, false])
        let read = ChatScreenLayout.buildItems([row(1, id: "a"), row(2, id: "b")], isGroupChat: false, highlightedTimestamp: nil)
        XCTAssertEqual(configs(ChatRowMarks.apply(to: read, pinned: [], picked: nil, seenEdited: ["a"])).map(\.staysEdited), [true, false])
    }

    func testAMessageRefusedByOurBlockSaysSoWhileTheyAreBlocked() {
        let refused = row(1, id: "a", fields: ["is_outgoing": true, "server_status": "failed", "fail_reason": "blocked", "error": "not-acceptable"])
        let other = row(2, id: "b", fields: ["is_outgoing": true, "server_status": "failed", "fail_reason": "delivery"])
        let items = ChatScreenLayout.buildItems([refused, other], isGroupChat: false, highlightedTimestamp: nil)
        XCTAssertEqual(configs(ChatRowMarks.apply(to: items, pinned: [], picked: nil, isBlocked: true)).map(\.isRefusedByBlock), [true, false])
        XCTAssertEqual(configs(ChatRowMarks.apply(to: items, pinned: [], picked: nil)).map(\.isRefusedByBlock), [false, false])
        XCTAssertEqual(ChatFailedLine.reason(refused), "Not sent", "unblocked since: plain, with Retry")
    }

    func testAMessageToARoomThatNeverSaidWhatItIsSaysWhyInOurWords() {
        let failed = row(1, id: "a", fields: [
            "is_outgoing": true, "server_status": "failed", "fail_reason": "room_unknown", "error": "the room did not say what it is"
        ])
        XCTAssertEqual(ChatFailedLine.reason(failed), "Not sent: the room did not say whether it is encrypted")
    }

    func testAMessageToAGroupThatCanNoLongerBeEncryptedSaysSoInOurWords() {
        func failed(_ error: String, url: String? = nil) -> TackyMessage {
            let files: JSONValue = .array(url.map { [["url": .string($0), "name": "norma.pdf", "mime": "application/pdf"]] } ?? [])
            return row(1, id: "a", fields: [
                "is_outgoing": true, "server_status": "failed", "fail_reason": "encrypt", "error": .string(error),
                "content": ["type": url == nil ? "text" : "media", "attachments": files]
            ])
        }
        func said(_ message: TackyMessage, canEncrypt: Bool = false) -> String {
            let items = ChatScreenLayout.buildItems([message], isGroupChat: true, highlightedTimestamp: nil)
            let isOpenRoom = configs(ChatRowMarks.apply(to: items, pinned: [], picked: nil, canEncrypt: canEncrypt)).first?.isRefusedByOpenRoom == true
            return ChatFailedLine.reason(message, isOpenRoom: isOpenRoom)
        }
        let held = "team@x can no longer be encrypted (not_members_only): not sent. Switch encryption off for this chat to write there"
        let text = "Not sent: this group can no longer be encrypted. Hold to send without encryption"
        XCTAssertEqual(said(failed(held)), text)
        XCTAssertEqual(said(failed("team@x cannot use OMEMO (not_members_only)")), text, "tried again once encryption is off")
        let file = "Not sent: this group can no longer be encrypted. Disable encryption and send it again"
        for error in [held, "an encrypted file is not sent without encryption", "an encrypted album is not sent without encryption"] {
            XCTAssertEqual(said(failed(error, url: "aesgcm://files.x/norma.pdf#00")), file, "an encrypted file never goes in the clear")
        }
        XCTAssertEqual(ChatFailedLine.reason(failed(held), isOpenRoom: true, isHeldByLobby: true), file, "a lobby's menu has no way to the clear")
        XCTAssertEqual(said(failed(held), canEncrypt: true), "Could not encrypt", "members only again: plain, with Retry")
        let inClear = "an encrypted file is not sent without encryption"
        XCTAssertEqual(said(failed(inClear, url: "aesgcm://files.x/norma.pdf#00"), canEncrypt: true), inClear, "any other chat: as before")
        XCTAssertEqual(said(failed("no usable recipients")), "no usable recipients")
    }

    func testTheMarkedRowsAreKeptUntilTheRowsOrAMarkChange() {
        let items = ChatScreenLayout.buildItems([row(1, id: "a"), row(2, id: "b")], isGroupChat: false, highlightedTimestamp: nil)
        var marks = ChatRowMarks()
        marks.set(items: items)
        marks.set(pinned: [.id("a")])
        let drawn = marks.rows
        XCTAssertEqual(configs(drawn).map(\.isPinned), [true, false])
        XCTAssertEqual(Array(marks.pinnedRows.keys), [.id("a")])
        XCTAssertEqual(marks.pinnedRows[.id("a")]?.timestamp, 1)

        // The same marks again: the very array the list drew, no diff to run.
        marks.set(pinned: [.id("a")])
        marks.set(picked: nil)
        XCTAssertTrue(sameStorage(marks.rows, drawn))

        marks.set(picked: [.id("b")])
        XCTAssertEqual(configs(marks.rows).map(\.selection), [.unpicked, .picked])
        marks.set(picked: nil)
        marks.set(pinned: [])
        XCTAssertTrue(sameStorage(marks.rows, items), "nothing to mark: the rows themselves")
        XCTAssertTrue(marks.pinnedRows.isEmpty)
    }

    func testAPageRedrawnForAKeystrokeHandsTheListTheSameRows() async throws {
        let account = account
        let transport = FakeTransport()
        let chat = chat
        transport.answerRequests(store: FakeSyncStore(["pins/\(chat)": #"[{"id":"s1","at":1}]"#])) { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "blocking list": return []
            case "message goto_reply": return ["anchor": 1, "messages": [row(1, id: "a").raw]]
            case "message history": return [row(1, id: "a").raw, row(2, id: "b").raw]
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatViewModel(appEnv: env, owner: try BareJID(account), peer: try BareJID(chat))
        Task { await model.start() }
        await waitUntil { await MainActor.run { configs(model.markedItems).map(\.isPinned) == [true, false] } }
        XCTAssertEqual(model.pinnedRows[.id("a")]?.timestamp, 1)

        let drawn = model.markedItems
        model.setDraftText("typing")
        XCTAssertTrue(sameStorage(model.markedItems, drawn))

        model.selection.toggle(row(2, id: "b"))
        XCTAssertEqual(configs(model.markedItems).map(\.selection), [.unpicked, .picked])
        model.stop()
    }

    func testARowGoneElsewhereIsPickedNoMore() async throws {
        let (model, transport) = try await viewModel()
        Task { await model.start() }
        await waitUntil { await MainActor.run { transport.last("sync", "list") != nil } }
        model.selection.toggle(row(1, id: "a"))
        model.selection.toggle(row(2, id: "b"))
        model.selection.toggle(row(3, id: "c"))
        transport.emit("message", "Deleted", ["acc": .string(account), "jid": .string(chat), "ids": ["a"]])
        await waitUntil { await MainActor.run { model.selection.count == 2 } }
        transport.emit("message", "Removed", ["acc": .string(account), "jid": .string(chat), "timestamp": 2])
        await waitUntil { await MainActor.run { model.selection.count == 1 } }
        XCTAssertTrue(model.selection.contains(row(3, id: "c")))
        transport.emit("message", "Cleared", ["acc": .string(account), "jid": .string(chat)])
        await waitUntil { await MainActor.run { !model.selection.isActive } }
        model.stop()
    }

    // MARK: - Frames

    private func viewModel() async throws -> (ChatViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests(store: FakeSyncStore()) { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "blocking list": return []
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
        let sent = transport.calls("message", "forward").map { "\($0.args["to"].stringValue) \($0.args["id"].stringValue)" }
        XCTAssertEqual(sent, ["x@example.org a", "x@example.org b", "y@example.org a", "y@example.org b"])
    }
}
