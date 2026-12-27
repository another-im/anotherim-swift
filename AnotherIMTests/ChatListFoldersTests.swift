import Foundation
import XCTest
@testable import AnotherIM

/// What the fake backend answers for the folders and the search, changed by the test.
private final class FolderServer: @unchecked Sendable {
    private let lock = NSLock()
    private var rowsValue: [JSONValue] = []
    private var tagsValue: JSONValue = .null
    private var searchValue: JSONValue = ["messages": []]

    var rows: [JSONValue] {
        get { lock.withLock { rowsValue } }
        set { lock.withLock { rowsValue = newValue } }
    }

    var tags: JSONValue {
        get { lock.withLock { tagsValue } }
        set { lock.withLock { tagsValue = newValue } }
    }

    var search: JSONValue {
        get { lock.withLock { searchValue } }
        set { lock.withLock { searchValue = newValue } }
    }
}

// The chat list's folders (backend tags), the swipe's Mark as read, and the
// message search under the chats: the built-in folders are judged from the
// rows, a custom one by its filter applied here too (never `tags match`); a read moves the read point to the
// newest message; a search finds messages a pause after the typing.
@MainActor
final class ChatListFoldersTests: XCTestCase {
    private let account = "me@example.org"

    private func row(_ jid: String, activity: Int64 = 0, unread: Int = 0, fields extra: TackyArgs = [:]) -> JSONValue {
        var fields: TackyArgs = [
            "jid": .string(jid),
            "last_activity": .number(Double(activity)),
            "unread": .number(Double(unread))
        ]
        if activity > 0 {
            fields["last_message"] = ["timestamp": .number(Double(activity)), "id": .string("r\(activity)"), "jid": .string(jid), "content": ["body": "hi"]]
        }
        fields.merge(extra) { $1 }
        return .object(fields)
    }

    private func tag(_ id: String, _ name: String, builtin: Bool, filter: JSONValue = [:]) -> JSONValue {
        ["id": .string(id), "name": .string(name), "builtin": .bool(builtin), "filter": filter]
    }

    private var builtInTags: [JSONValue] {
        [tag("all", "All", builtin: true), tag("unread", "Unread", builtin: true), tag("groupchats", "Groups", builtin: true)]
    }

    /// `sync <Changed>` of the account's `workspaces` (libtacky 1.3; 1.2's `tags <Changed>`).
    private func workspaces(_ records: [JSONValue], on transport: FakeTransport) {
        let value = JSONValue.object(["workspaces": .array(records), "removed": [], "gone": []]).serialized()
        transport.emit("sync", "Changed", ["acc": .string(account), "ns": "shared", "key": "workspaces", "value": .string(value), "ts": 10, "remote": true])
    }

    private func model(_ server: FolderServer) async throws -> (ChatsListViewModel, FakeTransport) {
        let account = account
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(account)]
            case "account get": return ["jid": .string(account), "enabled": true]
            case "blocking list": return []
            case "chatlist get": return .array(server.rows)
            case "nick get": return ""
            case "tags list": return server.tags
            case "tags active": return "all"
            case "message search": return server.search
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

    private func jids(_ model: ChatsListViewModel) -> [String] {
        (model.chats.values.first ?? []).map(\.entry.jid)
    }

    // MARK: - The rule

    func testTheBuiltInFoldersAreJudgedFromTheRow() throws {
        let owner = try BareJID(account)
        let plain = ChatListItem(owner: owner, entry: ChatEntry(["jid": "ann@example.org"]))
        let unread = ChatListItem(owner: owner, entry: ChatEntry(["jid": "bob@example.org", "unread": 2]))
        let room = ChatListItem(owner: owner, entry: ChatEntry(["jid": "team@conference.example.org?join", "groupchat": true]))

        XCTAssertTrue(ChatsListViewModel.folder("all", shows: plain, filter: nil))
        XCTAssertFalse(ChatsListViewModel.folder("unread", shows: plain, filter: nil))
        XCTAssertTrue(ChatsListViewModel.folder("unread", shows: unread, filter: nil))
        XCTAssertFalse(ChatsListViewModel.folder("groupchats", shows: unread, filter: nil))
        XCTAssertTrue(ChatsListViewModel.folder("groupchats", shows: room, filter: nil))
        // A custom folder: its filter, applied to the row.
        XCTAssertTrue(ChatsListViewModel.folder("work", shows: plain, filter: ChatListTagFilter.Compiled(["chats": ["ann@example.org"]])))
        XCTAssertFalse(ChatsListViewModel.folder("work", shows: unread, filter: ChatListTagFilter.Compiled(["chats": ["ann@example.org"]])))
        XCTAssertTrue(ChatsListViewModel.folder("work", shows: unread, filter: ChatListTagFilter.Compiled([:])))
    }

    func testAMutedChatCountsOnlyForAMention() {
        XCTAssertFalse(ChatsListViewModel.alertsUnread(ChatEntry(["jid": "a@example.org"])))
        XCTAssertTrue(ChatsListViewModel.alertsUnread(ChatEntry(["jid": "a@example.org", "unread": 1])))
        XCTAssertFalse(ChatsListViewModel.alertsUnread(ChatEntry(["jid": "a@example.org", "unread": 3, "muted": true, "muted_until": "never"])))
        XCTAssertTrue(ChatsListViewModel.alertsUnread(ChatEntry([
            "jid": "team@conference.example.org?join", "unread": 3, "unread_mentions": 1, "muted": true, "muted_until": "never"
        ])))
    }

    // MARK: - The list

    func testTheUnreadFolderDrawsTheUnreadChatsAndIsSelectedInTheBackend() async throws {
        let server = FolderServer()
        server.tags = .array(builtInTags)
        server.rows = [row("ann@example.org", activity: 300, unread: 2), row("bob@example.org", activity: 200)]
        let (model, transport) = try await model(server)
        XCTAssertEqual(jids(model), ["ann@example.org", "bob@example.org"])
        XCTAssertEqual(model.folderUnreadCounts["unread"], 1)
        let menu = ChatFolderMenu.entries(model.folders, active: "all", unread: model.unreadCount, onSelect: { _ in }, onEdit: {})
        let counts = menu.compactMap { if case .item(let item) = $0 { item.unread } else { nil } }
        XCTAssertEqual(counts, [0, 1, 0, 0], "All, Unread, Groups, Edit folders…")

        model.selectFolder("unread")
        XCTAssertEqual(model.activeFolderID, "unread")
        XCTAssertEqual(jids(model), ["ann@example.org"])
        // The device's own choice, an installation setting: never synced (sync-0.md §7.1).
        await eventually {
            let set = transport.last("setting", "set")
            return set?.args["key"].stringValue == TackyAPI.activeFolderSetting && set?.args["value"].stringValue == "unread"
        }

        // A search looks through every chat whatever the folder.
        model.searchString = "bob"
        XCTAssertEqual(jids(model), ["bob@example.org"])
    }

    // anotherim-js's tag-filter.ts: the filter is applied to the rows the
    // list holds, so a catch-up's bursts ask the backend nothing.
    func testACustomFolderFromAnotherDeviceIsFilteredHereAndNothingIsAsked() async throws {
        let server = FolderServer()
        server.tags = .array(builtInTags)
        server.rows = [row("ann@example.org", activity: 300), row("bob@example.org", activity: 200)]
        let (model, transport) = try await model(server)

        workspaces([["id": "work", "name": "Work", "ts": 1, "filter": ["jid": "bob@*", "chats": ["carol@example.org"]]]], on: transport)
        await eventually { model.folders.map(\.id) == ["all", "unread", "groupchats", "work"] }
        // The active folder is this device's own: chosen here.
        model.selectFolder("work")
        XCTAssertEqual(model.activeFolderID, "work")
        XCTAssertEqual(model.folders.last?.title, "Work")
        await eventually { jids(model) == ["bob@example.org"] }

        // Bursts of rows: drawn by the filter, the chips counted, nothing asked.
        for index in 0 ..< 5 {
            transport.emit("chatlist", "Item", ["acc": .string(account), "jid": "carol@example.org", "item": row("carol@example.org", activity: Int64(400 + index), unread: 1)])
            try await Task.sleep(for: .milliseconds(60))
        }
        await eventually { jids(model) == ["carol@example.org", "bob@example.org"] }
        XCTAssertEqual(model.folderUnreadCounts["work"], 1)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(transport.calls("tags", "match").isEmpty)
        XCTAssertTrue(transport.calls("sync", "set").isEmpty)

        // The folder removed elsewhere: back to every chat.
        workspaces([], on: transport)
        await eventually { model.activeFolderID == "all" }
        XCTAssertEqual(jids(model), ["carol@example.org", "ann@example.org", "bob@example.org"])
    }

    func testABackendWithoutTagsKeepsTheBuiltInFolders() async throws {
        let server = FolderServer()
        server.rows = [row("ann@example.org", activity: 300)]
        let (model, _) = try await model(server)
        XCTAssertEqual(model.folders.map(\.id), ["all", "unread", "groupchats"])
        XCTAssertEqual(model.activeFolderID, "all")
    }

    // MARK: - Mark as read

    func testMarkAsReadMovesTheReadPointToTheNewestMessage() async throws {
        let server = FolderServer()
        server.rows = [
            row("ann@example.org", activity: 300, unread: 2),
            row("team@conference.example.org?join", activity: 200, unread: 5, fields: ["groupchat": true])
        ]
        let (model, transport) = try await model(server)
        let rows = model.chats.values.first ?? []

        await model.markRead(try XCTUnwrap(rows.first { $0.entry.jid == "ann@example.org" }))
        let read = try XCTUnwrap(transport.calls("message", "mark_own_read").last)
        XCTAssertEqual(read.args["chat"].stringValue, "ann@example.org")
        XCTAssertEqual(read.args["id"].stringValue, "r300")
        XCTAssertEqual(transport.calls("message", "mark_displayed").last?.args["id"].stringValue, "r300")

        // A room gets `mark_displayed` too: libtacky sends it no marker,
        // only the XEP-0490 read point other clients read (as web).
        transport.clear()
        await model.markRead(try XCTUnwrap(rows.first { $0.entry.isRoom }))
        XCTAssertEqual(transport.calls("message", "mark_own_read").last?.args["chat"].stringValue, "team@conference.example.org?join")
        XCTAssertEqual(transport.calls("message", "mark_displayed").last?.args["id"].stringValue, "r200")
    }

    func testNothingUnreadSendsNoRead() async throws {
        let server = FolderServer()
        server.rows = [row("ann@example.org", activity: 300)]
        let (model, transport) = try await model(server)
        await model.markRead(try XCTUnwrap(model.chats.values.first?.first))
        XCTAssertTrue(transport.calls("message", "mark_own_read").isEmpty)
    }

    // MARK: - Message search

    func testTheSearchFindsMessagesAndNamesTheirChat() async throws {
        let server = FolderServer()
        server.rows = [row("ann@example.org", activity: 300, fields: ["name": "Ann"])]
        server.search = [
            "messages": [
                ["timestamp": 100, "chat_jid": "ann@example.org", "content": ["body": "the hello there"]],
                ["timestamp": 250, "chat_jid": "zed@example.org", "content": ["body": "hello again"]]
            ]
        ]
        let (model, transport) = try await model(server)

        model.searchString = "h"
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertTrue(transport.calls("message", "search").isEmpty, "one letter is not looked for in the messages")

        model.searchString = "hello"
        await eventually { model.messageHits.count == 2 }
        XCTAssertEqual(transport.calls("message", "search").last?.args["query"].stringValue, "hello")
        // Newest first; a chat the list has is named as its row, one it has not by its address.
        XCTAssertEqual(model.messageHits.map(\.message.timestamp), [250, 100])
        XCTAssertEqual(model.chat(of: model.messageHits[1]).name, "Ann")
        XCTAssertEqual(model.chat(of: model.messageHits[0]).name, "zed")

        model.searchString = ""
        XCTAssertTrue(model.messageHits.isEmpty)
    }

    func testABlockedContactStaysInTheListAndTheSearchAndARoomsPrivateChatGoes() async throws {
        let server = FolderServer()
        let privateChat = "den@rooms.example.org/Bob"
        server.rows = [row("ann@example.org", activity: 300, unread: 2), row(privateChat, activity: 200, unread: 3, fields: ["pm": true, "nick": "Bob"])]
        server.search = [
            "messages": [
                ["timestamp": 100, "chat_jid": "ann@example.org", "content": ["body": "hello"]],
                ["timestamp": 90, "chat_jid": .string(privateChat), "content": ["body": "hello"]],
                ["timestamp": 80, "chat_jid": "den@rooms.example.org/Old", "occupant_id": "o2", "content": ["body": "hello"]]
            ]
        ]
        let (model, transport) = try await model(server)
        XCTAssertEqual(model.totalUnreadCount, 5)

        transport.emit("blocking", "Changed", ["acc": .string(account), "list": ["ann@example.org", .string(privateChat)]])
        transport.emit("sync", "Changed", [
            "acc": .string(account), "ns": "shared", "key": "hide/den@rooms.example.org/occ:o2",
            "value": .string(ChatHiddenSenders.value(nick: "Old")), "ts": 10, "remote": true
        ])
        await eventually { self.jids(model) == ["ann@example.org"] }
        XCTAssertTrue(try model.isBlocked(XCTUnwrap(model.chats.values.first?.first)), "the row's mark")
        XCTAssertEqual(model.totalUnreadCount, 2, "a blocked contact's unread is counted, as anotherim-js counts it")

        model.searchString = "hello"
        await eventually { !model.messageHits.isEmpty }
        XCTAssertEqual(model.messageHits.map(\.chatJID), ["ann@example.org"], "one with no row is known by its message's occupant id")
    }

    func testTheQueryIsBoldInTheFoundLine() {
        let text = ChatListMessageHitRow.highlighted("Hello, hello world", query: "HELLO")
        let bold = text.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(text[$0.range].characters) }
        XCTAssertEqual(bold, ["Hello", "hello"])
    }
}
