import Foundation
import XCTest
@testable import AnotherIM

/// The open chat's life past its first page: a page pushed over the
/// screen keeps it open, an open reads no list whole, a row without a
/// draft leaves the composer, a dropped session lets the held ticks go.
@MainActor
final class ChatScreenLifecycleTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let base: Int64 = 1_780_000_000_000_000
    private let hour: Int64 = 3_600_000_000

    private func row(_ timestamp: Int64, outgoing: Bool = false) -> JSONValue {
        [
            "timestamp": .number(Double(timestamp)), "id": .string("r\(timestamp)"), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
            "from_jid": outgoing ? "me@example.org" : "ann@example.org",
            "server_status": "sent", "content": ["type": "text", "body": "hi"]
        ]
    }

    private func entry(_ fields: [String: JSONValue] = [:]) -> ChatEntry {
        var object: [String: JSONValue] = ["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"]
        object.merge(fields) { _, new in new }
        return ChatEntry(.object(object))
    }

    private func makeEnvironment(rows: [JSONValue], store: FakeSyncStore? = nil) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let answer: @Sendable (FakeTransport.SentFrame) -> JSONValue? = { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                return .array(Array(rows.suffix(frame.args["limit"].intValue)))

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                return .array([])

            default:
                return .null
            }
        }
        if let store {
            transport.answerRequests(store: store, answer)
        } else {
            transport.answerRequests(answer)
        }
        return (env, transport)
    }

    private func emitNew(_ transport: FakeTransport, _ timestamp: Int64) {
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": row(timestamp)])
    }

    // MARK: Covered, not gone

    func testAPagePushedOverTheChatKeepsItOpen() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry())
        let hold = ChatScreenHold(chat: model)
        hold.appeared()
        await waitUntil { await MainActor.run { model.messages.count == 1 } }
        XCTAssertEqual(transport.calls("message", "history").count, 1)

        // The contact's page over the chat: the events still land.
        hold.disappeared()
        emitNew(transport, base + hour)
        await waitUntil { await MainActor.run { model.messages.count == 2 } }

        // Back: shown as it was, nothing read again.
        hold.appeared()
        await settle()
        XCTAssertEqual(model.messages.count, 2)
        XCTAssertEqual(transport.calls("message", "history").count, 1, "the window is not read again")
        XCTAssertEqual(transport.calls("blocking", "list").count, 1)

        // Popped: the chat closes with it.
        hold.disappeared()
        model.stop()
        emitNew(transport, base + 2 * hour)
        await settle()
        XCTAssertEqual(model.messages.count, 2)
    }

    func testACoveredChatIsNotMarkedRead() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry())
        await model.start()
        await waitUntil { await MainActor.run { model.messages.count == 1 } }
        await waitUntil { await MainActor.run { !transport.calls("message", "mark_own_read").isEmpty } }

        model.cover()
        transport.clear()
        emitNew(transport, base + hour)
        await waitUntil { await MainActor.run { model.messages.count == 2 } }
        await settle()
        XCTAssertTrue(transport.calls("message", "mark_own_read").isEmpty, "nobody reads it")

        model.show()
        await waitUntil { await MainActor.run { !transport.calls("message", "mark_own_read").isEmpty } }
        model.stop()
    }

    func testThePaneKeepsItsChatOpenWithoutAScreen() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry())
        let pane = ChatPane()
        pane.show(model)
        await model.start()
        await waitUntil { await MainActor.run { model.messages.count == 1 } }

        // The window made narrow: the pane's screen goes, the chat stays.
        model.cover()
        model.stop()
        emitNew(transport, base + hour)
        await waitUntil { await MainActor.run { model.messages.count == 2 } }

        // Wide again: the same window, not a first page.
        await model.start()
        XCTAssertEqual(transport.calls("message", "history").count, 1)

        // Another chat in the pane: this one closes with its screen.
        pane.show(ChatViewModel(appEnv: env, owner: owner, peer: try BareJID("bob@example.org")))
        model.stop()
        emitNew(transport, base + 2 * hour)
        await settle()
        XCTAssertEqual(model.messages.count, 2)
    }

    /// The chat's menu opens the panel and asks it for the members; the
    /// padlock's keys open over the window instead (`showEncryption`), the
    /// panel left as it was.
    func testTheMenuAsksThePanelForTheMembers() {
        let pane = ChatPane()
        XCTAssertFalse(pane.isInfoOpen)
        pane.showMembers()
        XCTAssertTrue(pane.isInfoOpen)
        XCTAssertEqual(pane.asked, .members)
        XCTAssertEqual(EncryptionRoute.from(inModal: false, isWideWindow: true), .overWindow)
    }

    // MARK: No list read whole per open

    func testAnOpenReadsNeitherTheBlockListNorTheChatListAgain() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        let held = entry()
        env.heldChatRow = { _, jid in jid == "ann@example.org" ? held : nil }

        for _ in 0 ..< 3 {
            // Opened from the contacts: no row handed in.
            let model = ChatViewModel(appEnv: env, owner: owner, peer: peer)
            await model.start()
            await waitUntil { await MainActor.run { model.entry != nil && model.messages.count == 1 } }
            model.stop()
        }
        XCTAssertEqual(transport.calls("blocking", "list").count, 1, "read once, kept for the account")
        XCTAssertTrue(transport.calls("chatlist", "get").isEmpty, "the row is the list's")
        XCTAssertTrue(transport.calls("roster", "get").isEmpty)
    }

    func testTheBlockListHeardIsTheOneAChatOpensWith() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        env.noteBlocked(account: owner, list: ["ANN@example.org"])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry())
        await model.start()
        await waitUntil { await MainActor.run { model.isBlocked } }
        XCTAssertTrue(transport.calls("blocking", "list").isEmpty)

        transport.emit("blocking", "Changed", ["acc": "me@example.org", "list": []])
        await waitUntil { await MainActor.run { !model.isBlocked } }
        XCTAssertEqual(env.blockedJIDs[owner], [])
        model.stop()
    }

    func testAReconnectAsksNoOMEMOAgain() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry())
        await model.start()
        await waitUntil { await MainActor.run { model.messages.count == 1 } }
        await waitUntil { await MainActor.run { !transport.calls("omemo", "is_enabled").isEmpty } }
        let asked = transport.calls("omemo", "is_enabled").count

        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        await settle()
        XCTAssertEqual(transport.calls("omemo", "is_enabled").count, asked, "`omemo <Enabled>` keeps it")
        model.stop()
    }

    // MARK: Drafts

    // web's draft-sync.ts: a row's draft only when the key is there.
    func testARowWithoutADraftLeavesTheComposer() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry(["draft": "half a thought"]))
        await model.start()
        XCTAssertEqual(model.draftText, "half a thought")

        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "ann@example.org", "item": ["jid": "ann@example.org", "kind": "chat", "unread": 1]])
        await waitUntil { await MainActor.run { model.entry?.unread == 1 } }
        XCTAssertEqual(model.draftText, "half a thought")

        // An empty one is the draft taken back (sent from another device).
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "ann@example.org", "item": ["jid": "ann@example.org", "kind": "chat", "draft": ""]])
        await waitUntil { await MainActor.run { model.draftText.isEmpty } }
        model.stop()
    }

    // the stored draft is deleted only once the send is answered: a row heard before that still carries it
    func testASentDraftDoesNotComeBackWithTheRowHeardBeforeItsDelete() async throws {
        let (env, transport) = try await makeEnvironment(rows: [row(base)])
        let stored: [String: JSONValue] = ["draft": "left here", "draft_ts": .string(String(base))]
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry(stored))
        await model.start()
        XCTAssertEqual(model.draftText, "left here")

        let sent = await model.sendMessage("left here")
        XCTAssertTrue(sent)
        XCTAssertEqual(model.draftText, "")

        var item: [String: JSONValue] = ["jid": "ann@example.org", "kind": "chat", "unread": 0]
        item.merge(stored) { _, new in new }
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "ann@example.org", "item": .object(item)])
        await waitUntil { await MainActor.run { model.entry?.draft == "left here" } }
        await settle()
        XCTAssertEqual(model.draftText, "", "the words sent came back into the field")
        model.stop()
    }

    // words sent with a file go as its caption, no message send, which alone deleted the stored draft
    func testWordsSentWithAFileDeleteTheStoredDraft() async throws {
        let store = FakeSyncStore(["draft/ann@example.org": #"{"text":"with a picture"}"#])
        let (env, _) = try await makeEnvironment(rows: [row(base)], store: store)
        try await env.api().syncLoad("me@example.org")
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry(["draft": "with a picture"]))
        await model.start()
        XCTAssertEqual(model.draftText, "with a picture")

        model.tray.add([PickedAttachment(source: .data(Data([1, 2, 3])), name: "a.png", mime: "image/png", size: 3)])
        let sent = await model.sendTray("with a picture")
        XCTAssertTrue(sent)
        XCTAssertEqual(model.draftText, "")
        await waitUntil { store.value("draft/ann@example.org") == nil }
        model.stop()
    }

    func testCarriesDraftTellsAMissingKeyFromAnEmptyOne() {
        XCTAssertFalse(entry().carriesDraft)
        XCTAssertTrue(entry(["draft": ""]).carriesDraft)
        XCTAssertEqual(entry().draft, "")
    }

    // MARK: Held ticks

    func testTheTicksHeldGoWhenTheSessionDrops() async throws {
        let rows = (0 ..< 5).map { row(base + Int64($0) * hour, outgoing: true) }
        let (env, transport) = try await makeEnvironment(rows: rows)
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry())
        await model.start()
        await waitUntil { await MainActor.run { model.messages.count == 5 } }
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "connected"])
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        transport.emit("message", "Status", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(base + 2 * hour)), "remote_status": "read"])
        await settle()
        XCTAssertTrue(model.messages[2].remoteStatus.isEmpty, "held through the catch-up")

        // The catch-up never closes: the drop lets the tick go, and the next is not held.
        transport.emit("conn", "State", ["acc": "me@example.org", "state": "disconnected"])
        await waitUntil { await MainActor.run { model.messages[2].remoteStatus == "read" } }
        transport.emit("message", "Status", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(base + 3 * hour)), "remote_status": "read"])
        await waitUntil { await MainActor.run { model.messages[3].remoteStatus == "read" } }
        model.stop()
    }

    // MARK: Opened in place

    func testAMessageOpenedInPlaceTakesTheWaitingWordsOutOfItsRowAndTheQuotesOfIt() async throws {
        let waiting = "[OMEMO] Waiting for the key of the sender's device"
        func sealed(_ words: String, unreadable: String) -> JSONValue {
            var fields = row(base).objectValue
            fields["encryption"] = "omemo"
            fields["unreadable"] = .string(unreadable)
            fields["content"] = ["type": "text", "body": .string(words)]
            return .object(fields)
        }
        func reply(_ quoted: String) -> JSONValue {
            var fields = row(base + hour, outgoing: true).objectValue
            fields["reply_id"] = "s1"
            fields["reply_to_ts"] = .number(Double(base))
            fields["reply_body"] = .string(quoted)
            return .object(fields)
        }
        let (env, transport) = try await makeEnvironment(rows: [sealed(waiting, unreadable: "sealed"), reply(waiting)])
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry())
        await model.start()
        defer { model.stop() }
        await waitUntil { await MainActor.run { model.messages.count == 2 } }
        let banner = model.messages[0]
        XCTAssertEqual(model.current(banner).body, "Waiting for the key to this message")
        XCTAssertEqual(model.messages[1].quotedWords, "Waiting for the key to this message")

        let stored = reply("hello")
        transport.answerRequests { frame in
            (frame.module, frame.method) == ("message", "history") ? .array([stored]) : .null
        }
        transport.emit("message", "Edited", ["acc": "me@example.org", "jid": "ann@example.org", "message": sealed("hello", unreadable: "")])
        await waitUntil { await MainActor.run { model.messages[1].quotedWords == "hello" } }
        XCTAssertEqual(model.messages[0].body, "hello")
        XCTAssertEqual(model.current(banner).body, "hello")
        let drawn = model.items.compactMap { item -> String? in
            guard case .message(let container) = item else { return nil }
            return container.message.body
        }
        XCTAssertEqual(drawn, ["hello", "hi"])
    }

    // MARK: Autofetch

    func testOnlyARosterChatIsAContactsForTheAutofetch() {
        XCTAssertTrue(ChatViewModel.autoFetchesAsContact(entry()))
        XCTAssertFalse(ChatViewModel.autoFetchesAsContact(entry(["source": "chat"])))
        let room = ChatEntry(.object(["jid": "room@muc.example.org?join", "kind": "groupchat", "groupchat": true, "source": "bookmark"]))
        XCTAssertFalse(ChatViewModel.autoFetchesAsContact(room), "libtacky never takes an occupant for a contact")
        XCTAssertFalse(ChatViewModel.autoFetchesAsContact(nil))
    }
}
