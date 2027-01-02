import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// What `chatlist get` answers, changed by the test; `hold` leaves the
/// request out for the test to answer (`FakeTransport.answer`/`fail`).
private final class ChatListServer: @unchecked Sendable {
    private let lock = NSLock()
    private var rowsValue: [JSONValue] = []
    private var holdValue = false

    var rows: [JSONValue] {
        get { lock.withLock { rowsValue } }
        set { lock.withLock { rowsValue = newValue } }
    }

    var hold: Bool {
        get { lock.withLock { holdValue } }
        set { lock.withLock { holdValue = newValue } }
    }
}

// The chat list never loses a chat (web's store, `#rowsIn`/`#takeChats`):
// a row is only dropped by `chatlist Remove`, an answer of `chatlist get`
// never undoes a row that landed while it was out, a failed or empty answer
// keeps the rows, and a burst of rows is one publish. It asks the backend
// as little as web does: one `chatlist get` shared while it is out, nothing
// per row for a name.
@MainActor
final class ChatsListViewModelTests: XCTestCase {
    private let account = "me@example.org"

    private func row(_ jid: String, activity: Int64 = 0, unread: Int = 0, text: String? = nil, name: String = "") -> JSONValue {
        var fields: TackyArgs = [
            "jid": .string(jid),
            "name": .string(name),
            "last_activity": .number(Double(activity)),
            "unread": .number(Double(unread))
        ]
        if let text {
            fields["last_message"] = ["timestamp": .number(Double(activity)), "jid": .string(jid), "content": ["body": .string(text)]]
        }
        return .object(fields)
    }

    private func model(_ server: ChatListServer) async throws -> (ChatsListViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "blocking list": return []
            case "chatlist get": return server.hold ? nil : .array(server.rows)
            case "nick get": return ""
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let model = ChatsListViewModel(appEnv: env)
        await model.activate()
        return (model, transport)
    }

    private func eventually(timeout: Duration = .seconds(5), file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) async {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        XCTFail("the condition did not hold within \(timeout)", file: file, line: line)
    }

    private func item(_ transport: FakeTransport, _ row: JSONValue) {
        transport.emit("chatlist", "Item", ["acc": .string(account), "jid": row["jid"], "item": row])
    }

    private func rows(_ model: ChatsListViewModel) -> [ChatEntry] {
        (model.chats.values.first ?? []).map(\.entry)
    }

    private func entry(_ model: ChatsListViewModel, _ jid: String) -> ChatEntry? {
        rows(model).first { $0.jid == jid }
    }

    /// The `chatlist get` sent after `count` earlier ones, once it is out.
    private func heldRequest(_ transport: FakeTransport, after count: Int) async -> JSONValue? {
        await waitUntil { transport.calls("chatlist", "get").count > count }
        return transport.calls("chatlist", "get").last?.token
    }

    // MARK: - Ordering

    func testARowThatLandsWhileTheListIsAskedForWinsOverTheAnswer() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "old")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(entry(model, "ann@example.org")?.lastActivity, 100)

        server.hold = true
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        let tokenRequest = await heldRequest(transport, after: 1)
        let token = try XCTUnwrap(tokenRequest)

        // A new message lands while the list is out...
        item(transport, row("ann@example.org", activity: 200, unread: 3, text: "new"))
        await eventually { entry(model, "ann@example.org")?.unread == 3 }

        // ...and the answer the backend made before it comes after it.
        transport.answer(token, [row("ann@example.org", activity: 100, text: "old"), row("bob@example.org", activity: 50, text: "hi")])
        await eventually { entry(model, "bob@example.org") != nil }
        let ann = try XCTUnwrap(entry(model, "ann@example.org"))
        XCTAssertEqual(ann.lastActivity, 200)
        XCTAssertEqual(ann.unread, 3)
        XCTAssertEqual(ann.lastMessage?.content?.body, "new")
        XCTAssertEqual(model.totalUnreadCount, 3)
    }

    // web's api.ts `chatList`: a read still out answers whoever asks
    // meanwhile, and a burst of `Changed` is one read.
    func testAReadOutIsSharedAndChangedTogetherIsOneRead() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(transport.calls("chatlist", "get").count, 1)

        server.hold = true
        for _ in 0 ..< 3 {
            transport.emit("chatlist", "Changed", ["acc": .string(account)])
        }
        let firstRequest = await heldRequest(transport, after: 1)
        let first = try XCTUnwrap(firstRequest)
        // A clear while it is out asks again: the read out is shared.
        transport.emit("message", "Cleared", ["acc": .string(account), "jid": "bob@example.org"])
        try await Task.sleep(for: ChatsListViewModel.reloadDelay * 3)
        XCTAssertEqual(transport.calls("chatlist", "get").count, 2)

        transport.answer(first, [row("ann@example.org", activity: 300, text: "c")])
        await eventually { entry(model, "ann@example.org")?.lastActivity == 300 }
        await settle()
        XCTAssertEqual(transport.calls("chatlist", "get").count, 2)

        // Once answered, the next change reads again.
        server.hold = false
        server.rows = [row("ann@example.org", activity: 400, text: "d")]
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        await eventually { entry(model, "ann@example.org")?.lastActivity == 400 }
        XCTAssertEqual(transport.calls("chatlist", "get").count, 3)
    }

    // A session that comes up right after the list was read is not read
    // again, and its block list is the backend's `blocking Changed`.
    func testASessionUpRightAfterTheReadAsksNothing() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a")]
        let (_, transport) = try await model(server)
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertEqual(transport.calls("chatlist", "get").count, 1)
        XCTAssertEqual(transport.calls("blocking", "list").count, 1)
    }

    // MARK: - Rows are kept

    func testARowWithoutItsLastMessageStaysListed() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "hello"), row("bob@example.org", activity: 90, text: "yo")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(rows(model).count, 2)

        // Re-emitted while the tail could not be read: no last_message, no date.
        item(transport, row("ann@example.org", unread: 1))
        await eventually { entry(model, "ann@example.org")?.unread == 1 }
        let ann = try XCTUnwrap(entry(model, "ann@example.org"))
        XCTAssertEqual(ann.lastActivity, 100, "the row keeps its date")
        XCTAssertEqual(ann.lastMessage?.content?.body, "hello", "and its preview")
        XCTAssertEqual(rows(model).count, 2)

        // A row that is not listed is kept, and drawn again once it is.
        item(transport, row("carol@example.org"))
        let owner = try BareJID(account)
        await eventually { model.entry(owner: owner, jid: "carol@example.org") != nil }
        XCTAssertNil(entry(model, "carol@example.org"))
        item(transport, row("carol@example.org", activity: 300, text: "hi"))
        await eventually { entry(model, "carol@example.org") != nil }

        // Only a Remove drops a row.
        transport.emit("chatlist", "Remove", ["acc": .string(account), "jid": "bob@example.org"])
        await eventually { entry(model, "bob@example.org") == nil }
    }

    func testAClearedChatTakesItsEmptyRow() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "hello")]
        let (model, transport) = try await model(server)

        server.rows = [row("ann@example.org")]
        transport.emit("message", "Cleared", ["acc": .string(account), "jid": "ann@example.org"])
        item(transport, row("ann@example.org"))
        await eventually { entry(model, "ann@example.org") == nil }
        XCTAssertNil(model.entry(owner: try BareJID(account), jid: "ann@example.org")?.lastMessage)
    }

    func testAFailedOrEmptyReloadKeepsTheRows() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a"), row("bob@example.org", activity: 90, text: "b")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(rows(model).count, 2)

        server.hold = true
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        let failedRequest = await heldRequest(transport, after: 1)
        let failed = try XCTUnwrap(failedRequest)
        transport.fail(failed, "store locked")
        await eventually { model.loadError != nil }
        XCTAssertEqual(rows(model).count, 2)

        // A store not open yet answers an empty list.
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        let emptyRequest = await heldRequest(transport, after: 2)
        let empty = try XCTUnwrap(emptyRequest)
        transport.answer(empty, [])
        await settle()
        XCTAssertEqual(rows(model).count, 2)

        // The session coming up reseeds the account.
        server.hold = false
        server.rows = [row("ann@example.org", activity: 100, text: "a"), row("bob@example.org", activity: 90, text: "b"), row("carol@example.org", activity: 80, text: "c")]
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await eventually { rows(model).count == 3 }

        // A `connected` for a session that never went down asks nothing.
        let asked = transport.calls("chatlist", "get").count
        transport.emit("conn", "State", ["acc": .string(account), "state": "connected"])
        await settle()
        XCTAssertEqual(transport.calls("chatlist", "get").count, asked)
    }

    // MARK: - Bursts

    func testABurstOfRowsIsOnePublish() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a")]
        let (model, transport) = try await model(server)

        var publishes = 0
        let subscription = model.$listed.dropFirst().sink { _ in publishes += 1 }
        defer { subscription.cancel() }
        for index in 0 ..< 30 {
            item(transport, row("user\(index)@example.org", activity: Int64(200 + index), unread: 1, text: "m\(index)"))
        }
        await eventually { rows(model).count == 31 }
        try await Task.sleep(for: .milliseconds(200))
        // One frame gathers them; a slow simulator may take two to hand them over.
        XCTAssertLessThanOrEqual(publishes, 2)
        XCTAssertEqual(model.totalUnreadCount, 30)
        XCTAssertEqual(rows(model).first?.jid, "user29@example.org", "newest first")
        XCTAssertTrue(transport.calls("chatlist", "get").count == 1, "a row is no reason to read the list again")
    }

    // A steady stream of rows lands at most once per `steadyGap` (web's
    // batch.ts `steadyTimer`), and a row after a quiet spell within a frame.
    func testASteadyStreamOfRowsLandsInFewPublishes() async throws {
        let server = ChatListServer()
        let (model, transport) = try await model(server)

        var publishes = 0
        let subscription = model.$listed.dropFirst().sink { _ in publishes += 1 }
        defer { subscription.cancel() }
        for index in 0 ..< 20 {
            item(transport, row("user\(index)@example.org", activity: Int64(200 + index), text: "m"))
            try await Task.sleep(for: .milliseconds(30))
        }
        await eventually { rows(model).count == 20 }
        XCTAssertLessThanOrEqual(publishes, 5, "20 rows over 600 ms, one publish per 250 ms")
        XCTAssertGreaterThanOrEqual(publishes, 2)
    }

    // anotherim-js's unread.ts: a muted chat counts nothing on the badge,
    // mentions in it included; a timed mute that ended counts again.
    func testTheBadgeLeavesOutAMutedChatMentionsIncluded() async throws {
        func with(_ value: JSONValue, _ extra: [String: JSONValue]) -> JSONValue {
            .object(value.objectValue.merging(extra) { $1 })
        }
        let server = ChatListServer()
        server.rows = [
            row("ann@example.org", activity: 100, unread: 2, text: "a"),
            with(row("bob@example.org", activity: 90, unread: 5, text: "b"), ["muted": true, "muted_until": "never"]),
            with(row("team@conference.example.org?join", activity: 80, unread: 7, text: "c"), [
                "groupchat": true, "unread_mentions": 1, "muted": true, "muted_until": "never"
            ]),
            with(row("dan@example.org", activity: 70, unread: 3, text: "d"), ["muted": true, "muted_until": "2020-01-01T00:00:00Z"])
        ]
        let (model, transport) = try await model(server)
        XCTAssertEqual(model.totalUnreadCount, 5)
        let owner = try BareJID(account)
        XCTAssertEqual(model.unreadByThread, [
            ChatNotificationWithdrawal.thread(account: owner, chat: "ann@example.org"): 2,
            ChatNotificationWithdrawal.thread(account: owner, chat: "dan@example.org"): 3
        ])

        // A mute running out a moment from now puts the count back then.
        let soon = ISO8601DateFormatter().string(from: Date().addingTimeInterval(1.5))
        item(transport, with(row("bob@example.org", activity: 90, unread: 5, text: "b"), ["muted": true, "muted_until": .string(soon)]))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(model.totalUnreadCount, 5)
        await eventually { model.totalUnreadCount == 10 }
    }

    // A catch-up says `message OwnRead` for every chat it touched: the
    // delivered notifications are looked at once for the burst, not per chat.
    func testTheReadsOfABurstWithdrawTheirNotificationsTogether() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a")]
        let (model, transport) = try await model(server)
        var passes: [Set<String>] = []
        model.withdrawNotifications = { passes.append($0) }

        for index in 0 ..< 10 {
            transport.emit("message", "OwnRead", ["acc": .string(account), "jid": .string("user\(index)@example.org"), "timestamp": 5])
        }
        transport.emit("message", "OwnRead", ["acc": .string(account), "jid": "team@conference.example.org?join", "timestamp": 5])
        await eventually { !passes.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(passes.count, 1)
        let owner = try BareJID(account)
        XCTAssertEqual(passes.first?.count, 11)
        XCTAssertTrue(passes.first?.contains(ChatNotificationWithdrawal.thread(account: owner, chat: "team@conference.example.org")) ?? false)
    }

    func testTheBurstWaitsAFrameAfterQuietAndTheGapWhileBusy() {
        let now = ContinuousClock.now
        XCTAssertEqual(ChatsListViewModel.flushWait(lastFlush: nil, now: now), ChatsListViewModel.batchDelay)
        XCTAssertEqual(ChatsListViewModel.flushWait(lastFlush: now - .seconds(5), now: now), ChatsListViewModel.batchDelay)
        XCTAssertEqual(ChatsListViewModel.flushWait(lastFlush: now - .milliseconds(50), now: now), .milliseconds(200))
    }

    // web's chat-list.ts: `c.name || shortJid(c.jid)`; `ChatEntry.name`
    // carries the roster name, a published or carried nick and a room's
    // name, and a changed nick comes back as the row.
    func testARowIsNamedByTheBackendAloneAndNothingIsAsked() async throws {
        let server = ChatListServer()
        server.rows = [row("ann@example.org", activity: 100, text: "a")]
        let (model, transport) = try await model(server)
        let room = "team@conference.example.org?join"
        var roomFields = row(room, activity: 90, text: "m").objectValue
        roomFields["groupchat"] = true
        item(transport, .object(roomFields))
        await eventually { entry(model, room) != nil }
        let names = { Dictionary(uniqueKeysWithValues: (model.chats.values.first ?? []).map { ($0.entry.jid, model.displayName(for: $0)) }) }
        XCTAssertEqual(names()["ann@example.org"], "ann")
        XCTAssertEqual(names()[room], "team")

        transport.emit("nick", "Changed", ["acc": .string(account), "jid": "ann@example.org"])
        item(transport, row("ann@example.org", activity: 100, text: "a", name: "Ann"))
        await eventually { names()["ann@example.org"] == "Ann" }
        await settle()
        XCTAssertTrue(transport.calls("nick", "get").isEmpty)
        XCTAssertTrue(transport.calls("vcard", "fetch").isEmpty)
        XCTAssertTrue(transport.calls("muc", "room_info").isEmpty)
    }

    func testTheListIsWokenOnlyByWhatItHandles() {
        func event(_ module: String, _ name: String, _ args: JSONValue = ["acc": "me@example.org", "jid": "ann@example.org"]) -> XMPPEvent {
            XMPPEvent(TackyEvent(module: module, name: name, args: args))
        }
        XCTAssertTrue(ChatsListViewModel.wants(event("chatlist", "Item")))
        XCTAssertTrue(ChatsListViewModel.wants(event("chatlist", "Changed")))
        XCTAssertTrue(ChatsListViewModel.wants(event("blocking", "Changed")))
        XCTAssertTrue(ChatsListViewModel.wants(event("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])))
        XCTAssertFalse(ChatsListViewModel.wants(event("message", "CatchupStarted")), "one chat's bracket")
        XCTAssertFalse(ChatsListViewModel.wants(event("presence", "Changed")))
        XCTAssertFalse(ChatsListViewModel.wants(event("nick", "Changed")))
        XCTAssertFalse(ChatsListViewModel.wants(event("message", "New")))
        XCTAssertFalse(ChatsListViewModel.wants(event("omemo", "TrustList")))
    }

    // MARK: - Decoding

    func testClosedIsTrueOrOne() {
        XCTAssertTrue(ChatEntry(["jid": "a@example.org", "closed": true]).closed)
        XCTAssertTrue(ChatEntry(["jid": "a@example.org", "closed": 1]).closed)
        XCTAssertFalse(ChatEntry(["jid": "a@example.org", "closed": 0]).closed)
        XCTAssertFalse(ChatEntry(["jid": "a@example.org", "closed": false]).closed)
        XCTAssertFalse(ChatEntry(["jid": "a@example.org"]).closed)
        XCTAssertFalse(ChatsListViewModel.isListed(ChatEntry(["jid": "a@example.org", "last_activity": 5, "closed": 1])))
    }
}

// MARK: - Secret chats

extension ChatsListViewModelTests {
    private func secretRow(_ state: String) -> JSONValue {
        var fields = row("ann@example.org/Phone", activity: 100, text: "old").objectValue
        fields["kind"] = "secret"
        fields["otr_state"] = .string(state)
        return .object(fields)
    }

    func testARequestForASecretChatLiftsItsRowUntilItIsOver() async throws {
        let secret = "ann@example.org/Phone"
        let server = ChatListServer()
        server.rows = [row("bob@example.org", activity: 300, text: "b"), row("carol@example.org", activity: 200, text: "c"), secretRow("finished")]
        let (model, transport) = try await model(server)
        XCTAssertEqual(rows(model).last?.jid, secret)

        let asked = Int64(Date().timeIntervalSince1970 * 1_000_000)
        item(transport, secretRow("pending"))
        await eventually { rows(model).first?.jid == secret }
        let lifted = try XCTUnwrap(entry(model, secret)).lastActivity
        XCTAssertGreaterThanOrEqual(lifted, asked)
        XCTAssertEqual(entry(model, secret)?.lastMessage?.content?.body, "old")

        // said again, read again and accepted, it keeps the time it was asked at
        server.rows[2] = secretRow("pending")
        server.rows.append(row("dave@example.org", activity: 50, text: "d"))
        item(transport, secretRow("pending"))
        transport.emit("chatlist", "Changed", ["acc": .string(account)])
        await eventually { entry(model, "dave@example.org") != nil }
        XCTAssertEqual(entry(model, secret)?.lastActivity, lifted)
        item(transport, secretRow("encrypted"))
        await eventually { entry(model, secret)?.isLiveSecret == true }
        XCTAssertEqual(entry(model, secret)?.lastActivity, lifted)

        // over, it goes by its last message again
        item(transport, secretRow("finished"))
        await eventually { entry(model, secret)?.lastActivity == 100 }
        XCTAssertEqual(rows(model).map(\.jid), ["bob@example.org", "carol@example.org", secret, "dave@example.org"])
    }
}

// MARK: - Contact requests
extension ChatsListViewModelTests {
    /// the line a row draws, as the list builds it
    private func line(_ model: ChatsListViewModel, _ jid: String) -> String? {
        model.listed.items.first { $0.entry.jid == jid }.map { item in
            ChatListRow(
                avatars: model.appEnv.avatars,
                model: ChatListRowModel(item: item, today: .distantPast, isAsking: model.isAsking(item)),
                onAction: { _ in }
            )
            .previewText
        }
    }

    private func requestRow(_ jid: String, subscription: String = "") -> JSONValue {
        [
            "jid": .string(jid), "last_activity": 100, "subscription": .string(subscription),
            "last_message": [
                "timestamp": 100, "jid": .string(jid),
                "content": ["type": "subscription_request", "status": "", "body": "Subscription request"], "body": "Subscription request"
            ]
        ]
    }

    private func subscribe(_ transport: FakeTransport, _ jid: String) {
        transport.emit("roster", "Subscribe", [
            "acc": .string(account), "jid": .string(jid), "type": "subscribe", "nick": "Reed", "status": "", "preauth": false
        ])
    }

    /// a gateway's contacts asking at once: libtacky leaves the request the chat's last line after either answer
    func testAnAnsweredContactRequestLeavesItsRow() async throws {
        let (model, transport) = try await model(ChatListServer())
        let runtime = try await model.appEnv.xmppRuntime()
        let asking = (1...10).map { "\($0)@telegram.example.org" }
        for jid in asking {
            item(transport, requestRow(jid, subscription: "none"))
            subscribe(transport, jid)
        }
        await eventually { asking.allSatisfy { line(model, $0) == "Wants to be your contact" } }

        let accepted = ChatContactRequest(owner: try BareJID(account), peer: try BareJID(asking[0]))
        await accepted.start(runtime: runtime)
        await accepted.accept()
        for subscription in ["from", "both"] { item(transport, requestRow(asking[0], subscription: subscription)) }
        let declined = ChatContactRequest(owner: try BareJID(account), peer: try BareJID(asking[1]))
        await declined.start(runtime: runtime)
        await declined.decline()
        item(transport, requestRow(asking[1]))
        await eventually { asking.prefix(2).allSatisfy { line(model, $0) == "Subscription request" } }
        XCTAssertTrue(asking.dropFirst(2).allSatisfy { line(model, $0) == "Wants to be your contact" }, "the others still wait")

        // accepted on another device: only the roster says so
        item(transport, requestRow(asking[2], subscription: "from"))
        await eventually { line(model, asking[2]) == "Subscription request" }
        accepted.stop()
        declined.stop()
    }

    /// a request said before the list was opened
    func testARequestHeardBeforeTheListIsStillAsked() async throws {
        let server = ChatListServer()
        server.rows = [requestRow("lena@example.org")]
        let (first, transport) = try await model(server)
        subscribe(transport, "lena@example.org")
        await eventually { line(first, "lena@example.org") == "Wants to be your contact" }
        let later = ChatsListViewModel(appEnv: first.appEnv)
        await later.activate()
        XCTAssertEqual(line(later, "lena@example.org"), "Wants to be your contact")
    }
}
