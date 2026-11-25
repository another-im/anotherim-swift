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

// The chat list's workspaces and the tabs inside them, the swipe's Mark as read, and the
// message search under the chats: a workspace holds what its rules take (libtacky's, matched here), the tabs
// (all, unread, groups, each contact group) are judged from the rows; a read moves the read point to the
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
            fields["last_message"] = ["timestamp": .number(Double(activity)), "id": .string("m\(activity)"), "jid": .string(jid), "content": ["body": "hi"]]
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
            case "workspaces list": return server.tags
            case "workspaces active": return "all"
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

        let colleague = ChatListItem(owner: owner, entry: ChatEntry(["jid": "eve@example.org", "groups": ["Colleagues"]]))

        XCTAssertTrue(ChatsListViewModel.folder("all", shows: plain))
        XCTAssertFalse(ChatsListViewModel.folder("unread", shows: plain))
        XCTAssertTrue(ChatsListViewModel.folder("unread", shows: unread))
        XCTAssertFalse(ChatsListViewModel.folder("groupchats", shows: unread))
        XCTAssertTrue(ChatsListViewModel.folder("groupchats", shows: room))
        // A contact group's tab: the row's roster groups.
        XCTAssertTrue(ChatsListViewModel.folder("group:Colleagues", shows: colleague))
        XCTAssertFalse(ChatsListViewModel.folder("group:Colleagues", shows: plain))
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

    func testTheUnreadTabDrawsTheUnreadChatsAndIsThisWindowsAlone() async throws {
        let server = FolderServer()
        server.tags = .array(builtInTags)
        server.rows = [row("ann@example.org", activity: 300, unread: 2), row("bob@example.org", activity: 200)]
        let (model, transport) = try await model(server)
        XCTAssertEqual(jids(model), ["ann@example.org", "bob@example.org"])
        XCTAssertEqual(model.folderUnreadCounts["unread"], 1)

        model.selectFolder("unread")
        XCTAssertEqual(model.activeFolderID, "unread")
        XCTAssertEqual(jids(model), ["ann@example.org"])
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertTrue(transport.calls("workspaces", "select").isEmpty)
        XCTAssertTrue(transport.calls("tags", "select").isEmpty)

        // A search looks through every chat whatever the folder.
        model.searchString = "bob"
        XCTAssertEqual(jids(model), ["bob@example.org"])
    }

    // A workspace made on another device: it holds what its rules take, a new row too; contact-group tabs
    // only in everything.
    func testAWorkspaceHoldsWhatItsRulesTakeWithContactGroupTabsOnlyInChats() async throws {
        let server = FolderServer()
        server.tags = .array(builtInTags)
        server.rows = [
            row("ann@example.org", activity: 300),
            row("bob@example.org", activity: 200, fields: ["groups": ["Colleagues"]])
        ]
        let (model, transport) = try await model(server)
        XCTAssertEqual(model.folders.map(\.id), ["all", "unread", "groupchats", "group:Colleagues"])

        transport.emit("tags", "Changed", [
            "active": "work",
            "tags": .array(builtInTags + [tag("work", "Work", builtin: false, filter: ["symbol": "💼", "color": "teal", "groups": ["Colleagues"]])])
        ])
        await eventually { model.workspaces.map(\.id) == ["all", "work"] }
        XCTAssertEqual(model.activeWorkspaceID, "work")
        XCTAssertEqual(model.workspaces.last?.title, "Work")
        XCTAssertEqual(model.workspaces.last?.color, "teal")
        await eventually { jids(model) == ["bob@example.org"] }
        XCTAssertEqual(model.folders.map(\.id), ["all", "unread", "groupchats"])

        // A new chat the workspace takes.
        let carol = row("carol@example.org", activity: 400, unread: 1, fields: ["groups": ["Colleagues"]])
        transport.emit("chatlist", "Item", ["acc": .string(account), "jid": "carol@example.org", "item": carol])
        await eventually { jids(model) == ["carol@example.org", "bob@example.org"] }
        XCTAssertEqual(model.folderUnreadCounts["unread"], 1)
        await eventually { model.workspaceUnreadCounts == ["all": 1, "work": 1] }

        // Back to everything from the title's menu: this device's choice, said to libtacky.
        model.selectWorkspace("all")
        XCTAssertEqual(jids(model), ["carol@example.org", "ann@example.org", "bob@example.org"])
        XCTAssertEqual(model.folders.map(\.id), ["all", "unread", "groupchats", "group:Colleagues"])
        await eventually { transport.last("workspaces", "select")?.args["id"].stringValue == "all" }

        // The workspace removed elsewhere while in front: back to everything.
        transport.emit("tags", "Changed", ["active": "work", "tags": .array(builtInTags)])
        await eventually { model.workspaces.map(\.id) == ["all"] }
        XCTAssertEqual(model.activeWorkspaceID, "all")
    }

    func testAWorkspaceOfAContactGroupShowsItsContactsWithNoConversationYet() async throws {
        let server = FolderServer()
        server.tags = .array(builtInTags + [
            tag("bucket", "Bucket", builtin: false, filter: ["groups": ["bucket"]]),
            tag("people", "People", builtin: false, filter: ["types": ["people"]])
        ])
        server.rows = [
            row("ann@example.org", activity: 300, fields: ["groups": ["bucket"]]),
            row("bob@example.org", fields: ["groups": ["bucket"]]),
            row("carol@example.org"),
            row("dan@example.org", fields: ["groups": ["bucket"], "closed": true])
        ]
        let (model, _) = try await model(server)
        XCTAssertEqual(jids(model), ["ann@example.org"], "everything lists conversations only")

        // The contact group picked: its contacts come in, written to or not; one closed by hand stays out.
        model.selectWorkspace("bucket")
        await eventually { jids(model) == ["ann@example.org", "bob@example.org"] }

        // Kinds alone would bring the whole roster: conversations only.
        model.selectWorkspace("people")
        await eventually { jids(model) == ["ann@example.org"] }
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
        XCTAssertEqual(read.args["id"].stringValue, "m300")
        XCTAssertEqual(transport.calls("message", "mark_displayed").last?.args["id"].stringValue, "m300")

        // A room gets `mark_displayed` too: libtacky sends it no marker,
        // only the XEP-0490 read point other clients read (as web).
        transport.clear()
        await model.markRead(try XCTUnwrap(rows.first { $0.entry.isRoom }))
        XCTAssertEqual(transport.calls("message", "mark_own_read").last?.args["chat"].stringValue, "team@conference.example.org?join")
        XCTAssertEqual(transport.calls("message", "mark_displayed").last?.args["id"].stringValue, "m200")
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

    func testTheQueryIsBoldInTheFoundLine() {
        let text = ChatListMessageHitRow.highlighted("Hello, hello world", query: "HELLO")
        let bold = text.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(text[$0.range].characters) }
        XCTAssertEqual(bold, ["Hello", "hello"])
    }
}
