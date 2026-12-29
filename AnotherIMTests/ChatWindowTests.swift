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
        holds: @escaping @Sendable (String) -> Bool = { _ in false },
        readPoint: JSONValue = .null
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

            case ("message", "own_read"):
                return readPoint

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

    func testEachPageOfHistoryReadsTheSharedPinsOnce() async throws {
        let all = (0 ..< 80).map { row(base + Int64($0) * hour) }
        let (model, transport) = try await makeModel { _ in all }
        await waitUntil { await MainActor.run { model.messages.count == 50 } }
        await settle()
        let opened = transport.calls("chats", "shared_pins").count
        model.loadOlder()
        await waitUntil { await MainActor.run { model.messages.count == 80 } }
        await waitUntil { transport.calls("chats", "shared_pins").count == opened + 1 }
        await settle()
        XCTAssertEqual(transport.calls("chats", "shared_pins").count, opened + 1)
        // nothing older: no page, no read
        model.loadOlder()
        await waitUntil { transport.calls("message", "history").count == 3 }
        await settle()
        XCTAssertEqual(transport.calls("chats", "shared_pins").count, opened + 1)
        model.stop()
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

    func testAReactionToldKeepsWhoseCameInTheClear() async throws {
        let all = [row(base, outgoing: true)]
        let (model, transport) = try await makeModel { _ in all }
        await waitUntil { await MainActor.run { model.messages.count == 1 } }
        transport.emit("message", "Reactions", [
            "acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(base)),
            "reactions": ["👍": ["reactors": ["ann@example.org"], "mine": false, "unsealed": ["ann@example.org"]]]
        ])
        await waitUntil { await MainActor.run { !model.messages[0].reactions.isEmpty } }
        XCTAssertEqual(model.messages[0].reactions, ["👍": TackyReaction(reactors: ["ann@example.org"], mine: false, unsealed: ["ann@example.org"])])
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

// the window's cap (ChatViewModel.windowCap)
extension ChatWindowTests {
    private func stored(_ index: Int, outgoing: Bool = false, status: String = "sent") -> JSONValue {
        var fields = row(base + Int64(index) * hour, outgoing: outgoing).objectValue
        fields["id"] = .string("r\(index)")
        fields["server_status"] = .string(status)
        return .object(fields)
    }

    private func stamps(_ range: Range<Int>) -> [Int64] {
        range.map { base + Int64($0) * hour }
    }

    /// the reader at the top of the window, and a page asked from there
    private func pageUp(_ model: ChatViewModel) async {
        let oldest = model.messages.first?.timestamp
        model.readerPlace = ScrollEngineReaderPlace(id: model.items[0].id, offset: 0)
        model.loadOlder()
        await waitUntil { await MainActor.run { model.messages.first?.timestamp != oldest } }
    }

    func testAWindowPagedPastTheCapDropsTheFarEndAndPagesItBack() async throws {
        let store = Locked((0 ..< 800).map { stored($0) })
        let readPoint: JSONValue = ["timestamp": .number(Double(base + 760 * hour)), "unread": 39]
        let (model, transport) = try await makeModel(store: { _ in store.value }, readPoint: readPoint)
        let marked: @Sendable () -> [String] = { transport.calls("message", "mark_own_read").map { $0.args["id"].stringValue } }
        let lineID = ChatScreenItem.newMessagesID
        let firstUnreadID = ChatScreenItem.messageID(base + 761 * hour)
        await waitUntil { await MainActor.run { model.items.contains { $0.id == lineID } } }
        await waitUntil { marked() == ["r799"] }

        // up through the history: the newest rows go, never more than a page past the cap
        for _ in 0 ..< 14 {
            await pageUp(model)
            XCTAssertLessThanOrEqual(model.messages.count, ChatViewModel.windowCap + ChatViewModel.pageSize)
        }
        XCTAssertEqual(model.messages.map(\.timestamp), stamps(50 ..< 550), "whole, from where the reader is")
        XCTAssertFalse(model.atTail)
        XCTAssertFalse(model.items.contains { $0.id == lineID }, "its row is not in the window")
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))

        // a message while the tail is out of the window waits in the store, read nowhere
        store.value.append(stored(800))
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": stored(800)])
        transport.emit("message", "Tail", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(base + 800 * hour))])
        await settle()
        XCTAssertEqual(model.messages.last?.timestamp, base + 549 * hour)
        XCTAssertEqual(marked(), ["r799"])

        // down again: the oldest rows go, the tail comes back and the chat is live and read
        for _ in 0 ..< 20 where !model.atTail {
            let newest = model.messages.last?.timestamp
            model.readerPlace = ScrollEngineReaderPlace(id: model.items[model.items.count - 1].id, offset: 0)
            model.setAtBottom(false)
            model.setAtBottom(true)
            await waitUntil { await MainActor.run { model.messages.last?.timestamp != newest } }
            XCTAssertLessThanOrEqual(model.messages.count, ChatViewModel.windowCap + ChatViewModel.pageSize)
        }
        XCTAssertTrue(model.atTail)
        XCTAssertEqual(model.messages.map(\.timestamp), stamps(300 ..< 801))
        XCTAssertFalse(model.olderExhausted)
        let line = model.items.firstIndex { $0.id == lineID }
        XCTAssertNotNil(line, "the line is back over the first unread row")
        XCTAssertEqual(line.flatMap { model.items[($0 + 1)...].first { $0.rowTimestamp != nil }?.id }, firstUnreadID)
        await waitUntil { marked().last == "r800" }

        // live at the tail again
        store.value.append(stored(801))
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": stored(801)])
        let live = base + 801 * hour
        await waitUntil { await MainActor.run { model.messages.last?.timestamp == live } }
        await waitUntil { marked().last == "r801" }
        XCTAssertEqual(model.messages.count, 502)

        // and up again from the trimmed top
        await pageUp(model)
        XCTAssertEqual(model.messages.first?.timestamp, base + 250 * hour)
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        model.stop()
    }

    func testATrimKeepsWhatTheChatStillNeeds() async throws {
        let store = Locked((0 ..< 900).map { stored($0) })
        let (model, transport) = try await makeModel(store: { _ in store.value })
        await waitUntil { await MainActor.run { model.messages.count == 50 } }

        // the reader at the newest row: the page above is the list filling up, nothing goes
        for _ in 0 ..< 10 {
            let oldest = model.messages.first?.timestamp
            model.readerPlace = nil
            model.loadOlder()
            await waitUntil { await MainActor.run { model.messages.first?.timestamp != oldest } }
        }
        XCTAssertEqual(model.messages.count, 550)
        XCTAssertTrue(model.atTail)

        // a row picked
        model.selection.toggle(model.messages[540])
        await pageUp(model)
        XCTAssertEqual(model.messages.count, 600)
        model.selection.clear()

        // a row on its way out
        let sending = stored(900, outgoing: true, status: "pending")
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": sending])
        await waitUntil { await MainActor.run { model.messages.count == 601 } }
        await pageUp(model)
        XCTAssertEqual(model.messages.count, 651)
        XCTAssertTrue(model.atTail)

        // sent: the next page trims down to the cap
        transport.emit("message", "Status", ["acc": "me@example.org", "jid": "ann@example.org", "timestamp": .number(Double(base + 900 * hour)), "server_status": "sent"])
        await waitUntil { await MainActor.run { model.messages.last?.serverStatus == "sent" } }
        await pageUp(model)
        XCTAssertEqual(model.messages.count, ChatViewModel.windowCap)
        XCTAssertFalse(model.atTail)
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        model.stop()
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

extension ChatWindowTests {
    /// the window read again after a catch-up that covered its drawing comes back empty (the store's answer
    /// stopped at a gap it could not fill): what was drawn stays, never emptied and opened again
    func testAnEmptyReadAgainAfterACatchupKeepsTheWindow() async throws {
        let all = (0 ..< 10).map { row(base + Int64($0) * hour) }
        let (model, transport) = try await makeModel { direction in direction == "fresh" ? [] : all }
        await waitUntil { await MainActor.run { model.messages.count == 10 } }
        transport.emit("message", "CatchupStarted", ["acc": "me@example.org", "jid": ""])
        await settle()
        model.resetToBottom()
        await waitUntil { await MainActor.run { transport.calls("message", "history").filter { $0.args["tag"].stringValue.hasSuffix("/init") }.count == 2 } }
        await waitUntil { await MainActor.run { model.messages.count == 10 } }

        var emptied = false
        let watch = model.$items.dropFirst().sink { if $0.isEmpty { emptied = true } }
        defer { watch.cancel() }
        transport.emit("message", "CatchupDone", ["acc": "me@example.org", "jid": "", "count": 0])
        await waitUntil { await MainActor.run { transport.calls("message", "history").contains { $0.args["tag"].stringValue.hasSuffix("/fresh") } } }
        await settle()
        XCTAssertFalse(emptied, "the window was emptied")
        XCTAssertEqual(model.messages.map(\.timestamp), all.map { $0["timestamp"].int64Value })
        XCTAssertEqual(transport.calls("message", "history").filter { $0.args["tag"].stringValue.hasSuffix("/init") }.count, 2, "opened again")
        model.stop()
    }
}

/// a page back that brings only messages this device cannot read: libtacky counts them into the run of their day
/// (`absorbUnreadable`), which keeps its stamp at the day's newest and may stand below the top row, or one above it the
/// window does not draw (`runFits`), and answers the page empty; the top of the window says so
extension ChatWindowTests {
    private func run(_ timestamp: Int64, from first: Int64, count: Int = 3) -> JSONValue {
        [
            "timestamp": .number(Double(timestamp)), "jid": "ann@example.org", "from_jid": "ann@example.org", "unreadable": "run",
            "encryption": "omemo",
            "content": [
                "type": "unreadable", "count": .number(Double(count)), "not_for_us": .number(Double(count)), "crypto": 0,
                "first_ts": .number(Double(first)), "last_ts": .number(Double(timestamp))
            ]
        ]
    }

    private static let aboveID = ChatScreenItem.unreadableAboveID

    func testAnEmptyPageBackUnderARunCountingOlderMessagesSaysSoAtTheTop() async throws {
        let all = [row(base + 10 * hour), run(base + 12 * hour, from: base + 8 * hour), row(base + 13 * hour)]
        let (model, transport) = try await makeModel { _ in all }
        await waitUntil { await MainActor.run { model.messages.count == 3 } }
        XCTAssertNotEqual(model.items.first?.id, Self.aboveID)
        model.loadOlder()
        await waitUntil { await MainActor.run { transport.calls("message", "history").contains { $0.args["tag"].stringValue.hasSuffix("/old") } } }
        await waitUntil { await MainActor.run { model.items.first?.id == Self.aboveID } }
        XCTAssertEqual(model.messages.count, 3, "the line is no row of the history")
        XCTAssertEqual(Array(model.items.dropFirst()), ChatScreenLayout.buildItems(model.messages))
        model.stop()
    }

    func testARunToldAboveTheWindowDuringAnEmptyPageBackSaysSoAtTheTop() async throws {
        let all = [row(base + 10 * hour), row(base + 13 * hour)]
        let (model, transport) = try await makeModel(store: { _ in all }, holds: { $0 == "old" })
        await waitUntil { await MainActor.run { model.messages.count == 2 } }
        model.loadOlder()
        let page: @Sendable () -> FakeTransport.SentFrame? = {
            transport.calls("message", "history").last { $0.args["tag"].stringValue.hasSuffix("/old") }
        }
        await waitUntil { await MainActor.run { page() != nil } }
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": run(base + 5 * hour, from: base + 4 * hour)])
        await settle()
        try transport.answer(XCTUnwrap(page()?.token), .array([]))
        await waitUntil { await MainActor.run { model.items.first?.id == Self.aboveID } }
        XCTAssertEqual(model.messages.map(\.timestamp), [base + 10 * hour, base + 13 * hour], "a run above the oldest row is still not drawn")
        model.stop()
    }

    func testAnEmptyPageBackWithNothingUnreadableAboveAddsNoLine() async throws {
        let all = [row(base + 10 * hour), run(base + 12 * hour, from: base + 11 * hour), row(base + 13 * hour)]
        let (model, transport) = try await makeModel { _ in all }
        await waitUntil { await MainActor.run { model.messages.count == 3 } }
        model.loadOlder()
        await waitUntil { await MainActor.run { transport.calls("message", "history").contains { $0.args["tag"].stringValue.hasSuffix("/old") } } }
        await waitUntil { await MainActor.run { !model.isLoadingOlder } }
        await settle()
        XCTAssertEqual(model.items, ChatScreenLayout.buildItems(model.messages))
        model.stop()
    }
}
