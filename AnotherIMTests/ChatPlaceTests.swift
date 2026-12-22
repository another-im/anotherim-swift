import Foundation
import XCTest
@testable import AnotherIM

/// a chat left up in its history opens there again for the app's session, unless something in it is unread
@MainActor
final class ChatPlaceTests: XCTestCase {
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let base: Int64 = 1_780_000_000_000_000
    private let minute: Int64 = 60_000_000
    private let key = "me@example.org\nann@example.org"
    private var holds: [ChatScreenHold] = []
    private var host: ScrollEngineHost?

    override func tearDown() async throws {
        for hold in holds {
            hold.disappeared()
        }
        holds = []
        host?.close()
        host = nil
    }

    private func stamp(_ index: Int) -> Int64 {
        base + Int64(index) * minute
    }

    private func row(_ index: Int) -> JSONValue {
        [
            "timestamp": .number(Double(stamp(index))), "id": .string("r\(index)"), "is_outgoing": false, "jid": "ann@example.org",
            "from_jid": "ann@example.org", "server_status": "sent", "content": ["type": "text", "body": "hi"]
        ]
    }

    /// the store's rows and read point, answered as libtacky would: the newest page, pages either side,
    /// `message goto` around the nearest row
    private func makeEnv(store: Locked<[JSONValue]>, unread: Locked<Int>) async throws -> (AppEnvironment, FakeTransport) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let minute = minute
        transport.answerRequests { frame in
            let rows = store.value
            let limit = frame.args["limit"].intValue
            switch (frame.module, frame.method) {
            case ("message", "history"):
                if let before = frame.args["before"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value < before }.suffix(limit)))
                }
                if let after = frame.args["after"].int64 {
                    return .array(Array(rows.filter { $0["timestamp"].int64Value > after }.prefix(limit)))
                }
                return .array(Array(rows.suffix(limit)))

            case ("message", "goto"):
                let date = frame.args["date"].int64Value
                guard let nearest = rows.min(by: { abs($0["timestamp"].int64Value - date) < abs($1["timestamp"].int64Value - date) }) else {
                    return ["anchor": 0, "messages": []]
                }
                let anchor = nearest["timestamp"].int64Value
                let below = rows.filter { $0["timestamp"].int64Value < anchor }.suffix(limit / 2)
                let above = rows.filter { $0["timestamp"].int64Value >= anchor }.prefix(limit / 2 + 1)
                return ["anchor": .number(Double(anchor)), "messages": .array(Array(below) + Array(above))]

            case ("message", "own_read"):
                let newest = rows.last?["timestamp"].int64Value ?? 0
                return ["timestamp": .number(Double(newest - Int64(unread.value) * minute)), "unread": .number(Double(unread.value))]

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"):
                return .array([])

            default:
                return .null
            }
        }
        return (env, transport)
    }

    /// the chat opened from the list, its read point answered
    private func visit(_ env: AppEnvironment, _ transport: FakeTransport, peer: BareJID? = nil, entry: ChatEntry? = nil) async -> (ChatViewModel, ChatScreenHold) {
        let asked = transport.calls("message", "own_read").count
        let entry = entry ?? ChatEntry(.object(["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"]))
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer ?? self.peer, entry: entry)
        let hold = ChatScreenHold(chat: model)
        holds.append(hold)
        hold.appeared()
        await waitUntil { await MainActor.run { !model.messages.isEmpty } }
        await waitUntil { transport.calls("message", "own_read").count > asked }
        await settle()
        return (model, hold)
    }

    /// swiped back to the list: the screen goes, and the chat with it
    private func leave(_ hold: ChatScreenHold) async {
        hold.disappeared()
        holds.removeAll { $0 === hold }
        hold.chat.stop()
        await settle()
    }

    /// the list moved up to `index`'s row, as the list tells the screen
    private func scrollUp(_ model: ChatViewModel, to index: Int, offset: CGFloat) {
        model.readerPlace = ScrollEngineReaderPlace(id: ChatScreenItem.messageID(stamp(index)), offset: offset)
        model.setAtBottom(false)
    }

    func testAChatLeftUpInItsHistoryOpensThereAgain() async throws {
        let (env, transport) = try await makeEnv(store: Locked((1 ... 60).map(row)), unread: Locked(0))
        let (first, hold) = await visit(env, transport)
        XCTAssertNil(first.scrollRequest, "opened at the newest row")
        scrollUp(first, to: 30, offset: 24)
        await leave(hold)
        XCTAssertEqual(env.chatPlaces[key], ChatPlace(timestamp: stamp(30), offset: 24))

        let (again, _) = await visit(env, transport)
        await waitUntil { await MainActor.run { again.scrollRequest != nil } }
        XCTAssertEqual(again.scrollRequest?.id, ChatScreenItem.messageID(stamp(30)))
        XCTAssertEqual(again.scrollRequest?.position, .place(24))
        XCTAssertEqual(again.scrollRequest?.animated, false)
        XCTAssertTrue(transport.calls("message", "goto").isEmpty, "the row is in the newest page: nothing more is read")
    }

    func testARoomsPrivateChatKeepsItsOwnPlaceNotTheRooms() async throws {
        let (env, transport) = try await makeEnv(store: Locked((1 ... 60).map(row)), unread: Locked(0))
        let room = try BareJID("patrol@muc.example.org")
        let roomKey = "me@example.org\n\(RoomAddress.chat(room.rawValue))"
        env.chatPlaces[roomKey] = ChatPlace(timestamp: stamp(20), offset: -8)
        let kettle = ChatEntry(.object([
            "jid": "patrol@muc.example.org/Kettle", "kind": "chat", "source": "free", "pm": true,
            "room": "patrol@muc.example.org?join", "nick": "Kettle"
        ]))
        let (occupant, hold) = await visit(env, transport, peer: room, entry: kettle)
        XCTAssertNil(occupant.scrollRequest, "the room's place is not taken")
        scrollUp(occupant, to: 30, offset: 24)
        await leave(hold)
        XCTAssertEqual(env.chatPlaces["me@example.org\npatrol@muc.example.org/Kettle"], ChatPlace(timestamp: stamp(30), offset: 24))
        XCTAssertEqual(env.chatPlaces[roomKey], ChatPlace(timestamp: stamp(20), offset: -8))
    }

    func testThePlacesGoWithTheirAccountAndAllOfThemWithTheLock() async throws {
        let (env, transport) = try await PrivacyFixture.twoAccounts("me@example.org", "other@example.org") { _ in [] }
        let other = try BareJID("other@example.org")
        env.chatPlaces[key] = ChatPlace(timestamp: stamp(20), offset: -8)
        env.chatPlaces[ChatPlace.key(owner: other, chat: "ann@example.org")] = ChatPlace(timestamp: stamp(30), offset: 0)
        env.forgetChatPlaces(of: other)
        XCTAssertEqual(Array(env.chatPlaces.keys), [key])

        env.chatPlaces[ChatPlace.key(owner: other, chat: "ann@example.org")] = ChatPlace(timestamp: stamp(30), offset: 0)
        transport.emit("storage", "Locked", ["reason": "manual"])
        await waitUntil { await MainActor.run { env.chatPlaces.isEmpty } }
        XCTAssertTrue(env.chatPlaces.isEmpty)
    }

    func testAChatOpenedOnASearchHitWithEveryRowInViewIsRead() async throws {
        let (env, transport) = try await makeEnv(store: Locked((1 ... 10).map(row)), unread: Locked(1))
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: ChatEntry(.object(["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"])))
        model.landingTimestamp = stamp(9)
        let hold = ChatScreenHold(chat: model)
        holds.append(hold)
        hold.appeared()
        await waitUntil { await MainActor.run { model.messages.count == 10 } }
        XCTAssertFalse(model.atTail, "a goto slice is not taken for the tail")
        await settle()
        // the list lands on the hit, every row on screen and its end too: it never says it moved to its end
        model.rowsShown((1 ... 10).map { ChatScreenItem.messageID(stamp($0)) })
        await waitUntil { await MainActor.run { model.atTail } }
        await waitUntil { !transport.calls("message", "mark_own_read").isEmpty }
        XCTAssertEqual(transport.calls("message", "mark_own_read").last?.args["id"].stringValue, "r10")
    }

    func testAChatLeftAtItsNewestRowOpensThereAsBefore() async throws {
        let (env, transport) = try await makeEnv(store: Locked((1 ... 60).map(row)), unread: Locked(0))
        let (first, hold) = await visit(env, transport)
        scrollUp(first, to: 30, offset: 0)
        await leave(hold)
        let (second, again) = await visit(env, transport)
        await waitUntil { await MainActor.run { second.scrollRequest != nil } }

        // back down to the newest row, and away
        second.readerPlace = nil
        second.setAtBottom(true)
        await leave(again)
        XCTAssertNil(env.chatPlaces[key])
        let (third, _) = await visit(env, transport)
        XCTAssertNil(third.scrollRequest)
    }

    func testUnreadMessagesOpenTheChatAtTheNewMessagesLineInstead() async throws {
        let store = Locked((1 ... 60).map(row))
        let unread = Locked(0)
        let (env, transport) = try await makeEnv(store: store, unread: unread)
        let (first, hold) = await visit(env, transport)
        scrollUp(first, to: 30, offset: 0)
        await leave(hold)

        store.value += [61, 62].map(row)
        unread.value = 2
        let (second, again) = await visit(env, transport)
        await waitUntil { await MainActor.run { second.scrollRequest != nil } }
        XCTAssertEqual(second.scrollRequest?.id, ChatScreenItem.newMessagesID)
        await settle()
        XCTAssertEqual(second.scrollRequest?.id, ChatScreenItem.newMessagesID, "the place is not taken after the line")

        second.readerPlace = nil
        await leave(again)
        XCTAssertNil(env.chatPlaces[key], "the line's visit left at the newest row keeps nothing")
    }

    func testAPlaceAboveTheNewestPageIsReadAroundItsRow() async throws {
        let (env, transport) = try await makeEnv(store: Locked((1 ... 200).map(row)), unread: Locked(0))
        // left there after paging back, past the newest page
        env.chatPlaces[key] = ChatPlace(timestamp: stamp(20), offset: -8)

        let (again, _) = await visit(env, transport)
        await waitUntil { await MainActor.run { again.scrollRequest != nil } }
        XCTAssertEqual(transport.last("message", "goto")?.args["date"].int64Value, stamp(20))
        XCTAssertEqual(again.scrollRequest?.id, ChatScreenItem.messageID(stamp(20)))
        XCTAssertEqual(again.scrollRequest?.position, .place(-8))
        XCTAssertNotNil(ChatScreenLayout.index(of: stamp(20), in: again.messages))
        XCTAssertFalse(again.atTail, "the window is away from the newest rows: jump to latest shows")
    }

    func testAPlaceWhoseRowsAreGoneOpensAtTheNewestRow() async throws {
        let store = Locked((1 ... 60).map(row))
        let (env, transport) = try await makeEnv(store: store, unread: Locked(0))
        let (first, hold) = await visit(env, transport)
        scrollUp(first, to: 30, offset: 0)
        await leave(hold)

        // the history cleared: nothing to land on, and nothing kept from it
        store.value = []
        let asked = transport.calls("message", "own_read").count
        let entry = ChatEntry(.object(["jid": "ann@example.org", "kind": "chat", "source": "roster", "subscription": "both"]))
        let empty = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: entry)
        let emptyHold = ChatScreenHold(chat: empty)
        holds.append(emptyHold)
        emptyHold.appeared()
        await waitUntil { transport.calls("message", "own_read").count > asked }
        await settle()
        XCTAssertNil(empty.scrollRequest)
        XCTAssertTrue(transport.calls("message", "goto").isEmpty)
        await leave(emptyHold)
        XCTAssertNil(env.chatPlaces[key])

        // its row gone, rows since: the nearest row the store has, as web's lock reload takes it
        store.value = (1 ... 60).map(row)
        let (second, again) = await visit(env, transport)
        scrollUp(second, to: 30, offset: 0)
        await leave(again)
        store.value = [row(90)]
        let (third, _) = await visit(env, transport)
        await waitUntil { await MainActor.run { third.scrollRequest != nil } }
        XCTAssertEqual(third.scrollRequest?.id, ChatScreenItem.messageID(stamp(90)))
        XCTAssertTrue(third.atTail)
    }

    func testARestoredPlaceReadsNothingThatArrivesBelowIt() async throws {
        let store = Locked((1 ... 60).map(row))
        let (env, transport) = try await makeEnv(store: store, unread: Locked(0))
        let (first, hold) = await visit(env, transport)
        scrollUp(first, to: 30, offset: 0)
        await leave(hold)

        let (again, _) = await visit(env, transport)
        await waitUntil { await MainActor.run { again.scrollRequest != nil } }
        // the list landed on the place, away from the newest row
        again.readerPlace = ScrollEngineReaderPlace(id: ChatScreenItem.messageID(stamp(30)), offset: 0)
        again.setAtBottom(false)
        store.value.append(row(61))
        transport.emit("message", "New", ["acc": "me@example.org", "jid": "ann@example.org", "message": row(61)])
        await waitUntil { await MainActor.run { again.messages.count == 51 } }
        try await Task.sleep(for: ChatViewModel.landingSettle * 2)
        let marked: @Sendable () -> [String] = { transport.calls("message", "mark_own_read").map { $0.args["id"].stringValue } }
        XCTAssertFalse(marked().contains("r61"), "\(marked())")

        // scrolled down to it: read
        again.readerPlace = nil
        again.setAtBottom(true)
        await waitUntil { marked().contains("r61") }
    }

    func testAChatReplacedInTheWideWindowsPaneKeepsItsPlace() async throws {
        let (env, transport) = try await makeEnv(store: Locked((1 ... 60).map(row)), unread: Locked(0))
        let (first, hold) = await visit(env, transport)
        first.holdInPane()
        scrollUp(first, to: 40, offset: 6)
        await leave(hold)
        XCTAssertNil(env.chatPlaces[key], "the pane still holds the chat")
        first.releaseFromPane()
        XCTAssertEqual(env.chatPlaces[key], ChatPlace(timestamp: stamp(40), offset: 6))
    }

    func testTheListPutsThePlacesRowThatFarUnderTheTopEdge() {
        let host = ScrollEngineHost()
        self.host = host
        host.pump(0.1)
        host.model.items = ChatScreenLayout.buildItems(ScrollEngineFixtures.messages(count: 200))
        host.pump(0.2)
        let id = host.model.items[60].id
        host.model.scroll(.scrollToItem(id: id, position: .place(37), animated: false))
        host.pump(until: { host.model.leftPlace != nil })
        XCTAssertFalse(host.isAtBottom, host.geometry)
        let top = host.collectionView.adjustedContentInset.top
        XCTAssertEqual(host.screenY(of: id) ?? 0, top + 37, accuracy: 2, host.geometry)
    }
}

/// a value the store closure reads while the test changes it
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }
}
