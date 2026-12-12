import Combine
import Foundation
import XCTest
@testable import AnotherIM

/// The open chat's window kept up to date row by row (WP C): what a patch
/// or an append draws is what a rebuild would, `message Cleared` reads the
/// window again in place, and the events are picked before the main actor.
@MainActor
final class ChatWindowTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let base: Int64 = 1_780_000_000_000_000
    private let hour: Int64 = 3_600_000_000

    private func row(_ timestamp: Int64, outgoing: Bool = false, nick: String = "", body: String = "hi") -> JSONValue {
        [
            "timestamp": .number(Double(timestamp)), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
            "from_jid": outgoing ? "me@example.org" : "ann@example.org", "nick": .string(nick),
            "server_status": "sent", "content": ["type": "text", "body": .string(body)]
        ]
    }

    // MARK: Layout

    func testAppendAndPatchDrawWhatARebuildDraws() {
        // Runs of one author, a day turning, a group chat's avatars.
        // Hours, and the author's nick; none for our own.
        let stamps: [(Int64, String)] = [(0, "a"), (1, "a"), (2, ""), (30, "b"), (31, "b"), (32, "a")]
        var messages: [TackyMessage] = []
        var items: [ChatScreenItem] = []
        for (hours, nick) in stamps {
            messages.append(TackyMessage(row(base + hours * hour, outgoing: nick.isEmpty, nick: nick)))
            if !ChatScreenLayout.appendLast(of: messages, to: &items, isGroupChat: true, highlightedTimestamp: nil) {
                items = ChatScreenLayout.buildItems(messages, isGroupChat: true)
            }
            XCTAssertEqual(items, ChatScreenLayout.buildItems(messages, isGroupChat: true))
        }
        for index in messages.indices {
            let patched = ChatScreenLayout.item(at: index, in: messages, isGroupChat: true, highlightedTimestamp: nil)
            XCTAssertTrue(ChatScreenLayout.buildItems(messages, isGroupChat: true).contains(patched))
        }
    }

    func testInsertKeysByStampAndKeepsAnEqualRow() {
        var messages = [TackyMessage(row(base)), TackyMessage(row(base + 2))]
        XCTAssertEqual(ChatScreenLayout.insert(TackyMessage(row(base + 1)), into: &messages), .inserted)
        XCTAssertEqual(messages.map(\.timestamp), [base, base + 1, base + 2])
        XCTAssertEqual(ChatScreenLayout.insert(TackyMessage(row(base + 1)), into: &messages), .unchanged)
        XCTAssertEqual(ChatScreenLayout.insert(TackyMessage(row(base + 1, body: "edited")), into: &messages), .replaced)
        XCTAssertEqual(messages[1].body, "edited")
        XCTAssertEqual(ChatScreenLayout.index(of: base + 2, in: messages), 2)
        XCTAssertNil(ChatScreenLayout.index(of: base + 3, in: messages))
    }

    func testEqualityIgnoresTheWireTreesOnly() {
        var fields = row(base).objectValue
        let plain = TackyMessage(.object(fields))
        fields["styled"] = [["type": "p"]]
        XCTAssertEqual(plain, TackyMessage(.object(fields)), "the styled tree is not compared")
        fields["server_status"] = "delivered"
        XCTAssertNotEqual(plain, TackyMessage(.object(fields)))
        fields["server_status"] = "sent"
        fields["moderated_by"] = "room/mod"
        XCTAssertNotEqual(plain, TackyMessage(.object(fields)), "what is read from raw alone still counts")
    }

    // MARK: The view model

    /// `holds` leaves a direction's pages unanswered, for the test to answer.
    private func makeModel(
        store: @escaping @Sendable (String) -> [JSONValue],
        holds: @escaping @Sendable (String) -> Bool = { _ in false }
    ) async throws -> (ChatViewModel, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"):
                // The tag's direction, and the cursor, as the store would read them.
                let direction = frame.args["tag"].stringValue.components(separatedBy: "/").last ?? ""
                if holds(direction) { return nil }
                let rows = store(direction)
                let limit = frame.args["limit"].intValue
                if let before = frame.args["before"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value < before }.suffix(limit)))
                }
                if let after = frame.args["after"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value > after }.prefix(limit)))
                }
                return .array(Array(rows.suffix(limit)))

            case ("blocking", _):
                return .array([])

            default:
                return .null
            }
        }
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer)
        Task { await model.start() }
        return (model, transport)
    }

    func testClearedKeepsThePagesLoadedAboveTheNewest() async throws {
        let all = (0 ..< 80).map { row(base + Int64($0) * hour) }
        let cleared = Locked(false)
        let (model, transport) = try await makeModel { _ in cleared.value ? [] : all }
        await waitUntil { await MainActor.run { model.messages.count == 50 } }
        model.loadOlder()
        await waitUntil { await MainActor.run { model.messages.count == 80 } }

        // A Cleared the store did not act on (another chat's, an echo): every row stays.
        transport.emit("message", "Cleared", ["acc": "me@example.org", "jid": "ann@example.org"])
        await waitUntil { await MainActor.run { transport.calls("message", "history").contains { $0.args["tag"].stringValue.hasSuffix("/fresh") } } }
        await settle()
        await waitUntil { await MainActor.run { model.messages.count == 80 } }
        XCTAssertEqual(model.messages.first?.timestamp, base)

        // The history really cleared: the window goes.
        cleared.value = true
        transport.emit("message", "Cleared", ["acc": "me@example.org", "jid": "ann@example.org"])
        await waitUntil { await MainActor.run { model.messages.isEmpty && model.items.isEmpty } }
        model.stop()
    }

    func testReactorsAreNamedAsTheChatNamesThem() async throws {
        let (model, _) = try await makeModel { _ in [] }
        XCTAssertEqual(model.reactorName("me@example.org"), String(localized: .chatMessageYou))
        XCTAssertEqual(model.reactorName("ann@example.org/phone"), model.title)
        XCTAssertEqual(model.reactorName("stranger@example.net"), "stranger@example.net")
        model.stop()
    }

    func testTheChatStopsWithTheLastScreenShowingIt() async throws {
        let first = row(base)
        let (model, transport) = try await makeModel { _ in [first] }
        await waitUntil { await MainActor.run { model.messages.count == 1 } }

        // The wide window's pane, a chat swapped in: the coming screen starts
        // it before the going one stops it.
        await model.start()
        model.stop()
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": row(base + hour)])
        await waitUntil { await MainActor.run { model.messages.count == 2 } }
        model.stop()
    }

    func testAStatusRedrawsItsRowAlone() async throws {
        let all = (0 ..< 10).map { row(base + Int64($0) * hour, outgoing: true) }
        let (model, transport) = try await makeModel { _ in all }
        await waitUntil { await MainActor.run { model.messages.count == 10 } }
        let before = model.items
        let stamp = base + 4 * hour
        transport.emit("message", "Status", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(stamp)), "server_status": "delivered"])
        await waitUntil { await MainActor.run { model.messages[4].serverStatus == "delivered" } }
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        XCTAssertEqual(zip(before, model.items).filter { $0 != $1 }.map(\.1.rowTimestamp), [stamp])

        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": row(base + 40 * hour)])
        await waitUntil { await MainActor.run { model.messages.count == 11 } }
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        model.stop()
    }

    // web's history.ts `#heldTicks`: the read ticks of a catch-up land in
    // one redraw when the bracket closes; any other status at once.
    func testReadTicksWaitForTheCatchupToClose() async throws {
        let all = (0 ..< 10).map { row(base + Int64($0) * hour, outgoing: true) }
        let (model, transport) = try await makeModel { _ in all }
        await waitUntil { await MainActor.run { model.messages.count == 10 } }
        let status = { (index: Int64, fields: TackyArgs) in
            var args: TackyArgs = ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(self.base + index * self.hour))]
            args.merge(fields) { _, new in new }
            transport.emit("message", "Status", args)
        }
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        for index: Int64 in 2 ..< 8 {
            status(index, ["remote_status": "read"])
        }
        status(9, ["server_status": "delivered"])
        await waitUntil { await MainActor.run { model.messages[9].serverStatus == "delivered" } }
        XCTAssertTrue(model.messages.allSatisfy { $0.remoteStatus.isEmpty }, "the ticks are held")

        var publishes = 0
        let subscription = model.$items.dropFirst().sink { _ in publishes += 1 }
        defer { subscription.cancel() }
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 0])
        await waitUntil { await MainActor.run { model.messages[2].remoteStatus == "read" } }
        XCTAssertEqual(model.messages.filter { $0.remoteStatus == "read" }.count, 6)
        XCTAssertEqual(publishes, 1, "in one redraw")
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        model.stop()
    }

    // The phone locked and unlocked (the messages closed while away,
    // AppEnvironment.closeMainWhileAway): more than a page came meanwhile,
    // so the catch-up's reconcile page stops short of the tail.
    private func unlockAfter(_ newer: Int, store: Locked<[JSONValue]>, _ transport: FakeTransport) {
        let first = store.value.count
        store.value += (first ..< first + newer).map { row(base + Int64($0) * hour) }
        let newest = base + Int64(first + newer - 1) * hour
        transport.emit("message", "Tail", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(newest))])
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "ann@example.org", "count": .number(Double(newer))])
    }

    func testAReaderUpInTheHistoryStaysThereWhenACatchupStopsShortOfTheTail() async throws {
        let store = Locked((0 ..< 50).map { row(base + Int64($0) * hour) })
        let (model, transport) = try await makeModel { _ in store.value }
        await waitUntil { await MainActor.run { model.messages.count == 50 } }
        // Reading older messages, then the lock.
        model.setAtBottom(false)

        unlockAfter(120, store: store, transport)
        await waitUntil { await MainActor.run { model.messages.count == 100 } }
        XCTAssertEqual(model.messages.first?.timestamp, base, "the rows read stay: the list keeps its anchor on them")
        XCTAssertFalse(model.atTail, "a hole after the window: the rest comes by paging forward")
        XCTAssertEqual(transport.calls("message", "history").filter { $0.args["tag"].stringValue.hasSuffix("/init") }.count, 1, "never read again from the newest page")

        // Down to the end of the window: the rest comes in order, up to the tail.
        model.setAtBottom(true)
        await waitUntil { await MainActor.run { model.messages.count == 150 } }
        model.setAtBottom(false)
        model.setAtBottom(true)
        await waitUntil { await MainActor.run { model.messages.count == 170 && model.atTail } }
        XCTAssertEqual(model.messages.map(\.timestamp), (0 ..< 170).map { base + Int64($0) * hour })
        model.stop()
    }

    func testAReaderAtTheNewestRowFollowsTheChatPastTheHole() async throws {
        let store = Locked((0 ..< 50).map { row(base + Int64($0) * hour) })
        let (model, transport) = try await makeModel { _ in store.value }
        await waitUntil { await MainActor.run { model.messages.count == 50 } }

        unlockAfter(120, store: store, transport)
        let newest = base + 169 * hour
        await waitUntil { await MainActor.run { model.messages.last?.timestamp == newest } }
        XCTAssertEqual(model.messages.count, 50, "the newest page, as before")
        XCTAssertTrue(model.atTail)
        model.stop()
    }

    // The newest page asked again stays out a while (a slow link after the
    // unlock): the rows read stay drawn until it lands and replaces them in
    // one change, and nothing pages from them meanwhile.
    func testTheWindowStaysDrawnUntilTheNewestPageReplacesIt() async throws {
        let store = Locked((0 ..< 50).map { row(base + Int64($0) * hour) })
        let held = Locked(false)
        let (model, transport) = try await makeModel(store: { _ in store.value }, holds: { held.value && $0 == "init" })
        await waitUntil { await MainActor.run { model.messages.count == 50 } }
        var blank = false
        let subscription = model.$items.dropFirst().sink { if $0.isEmpty { blank = true } }
        defer { subscription.cancel() }
        let pages: @Sendable (String) -> [FakeTransport.SentFrame] = { direction in
            transport.calls("message", "history").filter { $0.args["tag"].stringValue.hasSuffix("/\(direction)") }
        }
        let newestStamp = base + 169 * hour

        held.value = true
        unlockAfter(120, store: store, transport)
        await waitUntil { await MainActor.run { pages("init").count == 2 } }
        await settle()
        XCTAssertEqual(model.messages.first?.timestamp, base, "the rows read are still drawn")
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        model.loadOlder()
        model.setAtBottom(false)
        model.setAtBottom(true)
        await settle()
        XCTAssertTrue(pages("old").isEmpty && pages("new").isEmpty, "nothing pages from the window going")

        let newest = Array(store.value.suffix(50))
        try transport.answer(XCTUnwrap(pages("init").last?.token), .array(newest))
        await waitUntil { await MainActor.run { model.messages.last?.timestamp == newestStamp } }
        XCTAssertEqual(model.messages.map(\.timestamp), (120 ..< 170).map { base + Int64($0) * hour })
        XCTAssertTrue(model.atTail)
        XCTAssertFalse(blank, "the list never went blank")
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        model.stop()
    }

    func testThePeersTypingEndsWhenNothingFollowsIt() async throws {
        let rows = [row(base)]
        let (model, transport) = try await makeModel { _ in rows }
        model.peerTypingTimeout = .milliseconds(200)
        await waitUntil { await MainActor.run { model.messages.count == 1 } }
        let composing = String(localized: .chatStatusComposing)
        let state = { (state: String) in
            transport.emit("message", "ChatState", ["acc": "me@example.org", "jid": "ann@example.org", "state": .string(state)])
        }

        // Their presence, the line under the name while nobody types.
        transport.emit("chatlist", "Item", ["acc": "me@example.org", "jid": "ann@example.org", "item": ["jid": "ann@example.org", "kind": "chat", "presence": "available"]])
        await waitUntil { await MainActor.run { model.subtitle == "Last seen recently" } }

        // A composing with nothing after it: read as paused once the time is
        // up, and being in the chat makes them online.
        state("composing")
        await waitUntil { await MainActor.run { model.subtitle == composing } }
        await waitUntil { await MainActor.run { model.subtitle == "Online" } }

        // A newer state ends it, and the timer with it; inactive is no words of its own.
        state("composing")
        await waitUntil { await MainActor.run { model.subtitle == composing } }
        state("inactive")
        await waitUntil { await MainActor.run { model.subtitle == "Last seen recently" } }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(model.subtitle, "Last seen recently")
        model.stop()
    }

    func testOnlyThisChatsEventsAreQueued() {
        func event(_ module: String, _ name: String, _ args: TackyArgs) -> XMPPEvent {
            XMPPEvent(TackyEvent(module: module, name: name, args: .object(args)))
        }
        let wants = { (event: XMPPEvent) in ChatViewModel.wants(event, owner: self.owner, chatJID: "ann@example.org") }
        XCTAssertTrue(wants(event("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": row(base)])))
        XCTAssertFalse(wants(event("message", "New", ["acc": "me@example.org", "jid": "bob@example.org", "message": row(base)])))
        XCTAssertFalse(wants(event("message", "New", ["acc": "other@example.org", "jid": "ann@example.org", "message": row(base)])))
        XCTAssertTrue(wants(event("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 3])))
        // The peer's presence is the header's line now (ChatPeerPresence.swift); another's is not.
        XCTAssertTrue(wants(event("presence", "Changed", ["acc": "me@example.org", "jid": "ann@example.org"])))
        XCTAssertFalse(wants(event("presence", "Changed", ["acc": "me@example.org", "jid": "bob@example.org"])))
    }
}

/// A value the store closure reads while the test changes it.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
