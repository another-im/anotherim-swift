import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The message menu as anotherim-js builds it (chat-actions.ts): its order, each group only where it applies, the
/// short menus of a failed and a hidden row, and how many lines the usual cases come to.
@MainActor
final class ChatMessageMenuTests: XCTestCase {
    private let env = AppEnvironment.makeForTesting(transport: FakeTransport())

    private struct Case {
        var isOwn = false
        var isRoom = false
        var body = "мясо хорошее"
        var media: [[String: JSONValue]] = []
        var failed = false
        var canEdit = false
        var canRetract = false
        var canRetry = false
        var plaintext = false
        var asFile = false
        var parts = 0
        var pins = ChatPinMenu(canPin: true)
        var canReport = false
        var seen = ChatSeenBy.none
        var hiding = ChatHideMenu.none
        var hidden = false
        var moderates = false
        var files: [KitMenuEntry] = []
    }

    private func message(_ spec: Case) -> TackyMessage {
        var fields: [String: JSONValue] = [
            "timestamp": 1_000_000, "id": "m1", "server_id": "s1", "is_outgoing": .bool(spec.isOwn),
            "jid": spec.isRoom ? "room@conf.example.org" : "peer@example.org",
            "chat_jid": spec.isRoom ? "room@conf.example.org?join" : "peer@example.org",
            "from_jid": spec.isOwn ? "me@example.org" : (spec.isRoom ? "room@conf.example.org/ann" : "peer@example.org")
        ]
        if spec.media.isEmpty {
            fields["content"] = ["body": .string(spec.body)]
        } else {
            fields["content"] = ["type": "media", "caption": .string(spec.body), "attachments": .array(spec.media.map { .object($0) })]
        }
        if spec.failed { fields["server_status"] = "failed" }
        return TackyMessage(.object(fields))
    }

    private func row(_ spec: Case) throws -> ChatMessageRow {
        let items = ChatScreenLayout.buildItems([message(spec)], isGroupChat: spec.isRoom, highlightedTimestamp: nil)
        guard case .message(var container) = try XCTUnwrap(items.last) else { throw XCTSkip("no message row") }
        if spec.hidden {
            var config = container.config
            config.isHidden = true
            container = ChatMessageContainerItem(message: container.message, config: config)
        }
        var row = ChatMessageRow(
            avatars: env.avatars, owner: try BareJID("me@example.org"),
            chat: try BareJID(spec.isRoom ? "room@conf.example.org" : "peer@example.org"), container: container,
            canRetry: spec.canRetry, canReply: !spec.failed, canReact: !spec.failed, canEdit: spec.canEdit, canRetract: spec.canRetract,
            canForward: true, allowsPlaintextFallback: spec.plaintext, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {},
            onReact: { _ in }, onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
        )
        row.isGroupChat = spec.isRoom
        if spec.isRoom {
            let authors = RoomAuthorsModel(room: "room@conf.example.org")
            authors.setCanModerate(spec.moderates)
            row.authors = authors
        }
        row.canDeleteForMe = true
        row.longWays = ChatLongWays(asFile: spec.asFile ? {} : nil, parts: spec.parts)
        row.pins = spec.pins
        row.canReport = spec.canReport
        row.seenBy = { spec.seen }
        row.hiding = { spec.hiding }
        let files = spec.files
        row.fileEntries = { files }
        return row
    }

    /// the menu's lines as ids, rules as "-", the reactions and the views line by their ids
    private func ids(_ spec: Case) throws -> [String] {
        let row = try row(spec)
        let entries = spec.hidden ? row.foldedEntries : row.menuEntries
        return entries.map { entry in
            if case .separator = entry { return "-" }
            return entry.id
        }
    }

    private func count(_ spec: Case) throws -> Int {
        try row(spec).menuEntries.filter { if case .item = $0 { true } else { false } }.count
    }

    private let read = ChatSeenBy(entries: [ChatSeenEntry(reader: ChatRoomReader(reader: "occ:ann", name: "ann", timestamp: 2_000_000, nick: "ann"), didRead: true)])

    private var picture: [String: JSONValue] {
        ["url": "https://files.example.net/cat.jpg", "type": "image", "mime": "image/jpeg", "name": "cat.jpg"]
    }

    private var pictureActs: [KitMenuEntry] {
        ["file.save", "file.share", "file.remove"].map { .item(KitMenuItem(id: $0, title: $0)) }
    }

    // MARK: - The four cases of the comparison

    /// own words in a room: Reply, Forward…, Edit, Copy text, Pin, Select; View XML; Delete…; the views line last
    func testOwnWordsInARoom() throws {
        let spec = Case(isOwn: true, isRoom: true, canEdit: true, canRetract: true, seen: read)
        XCTAssertEqual(try ids(spec), [
            "bar.reactions", "reply", "forward", "edit", "copy", "pin", "select", "-", "xml", "-", "delete", "-", "custom.views"
        ])
        XCTAssertEqual(try count(spec), 8)
    }

    /// a peer's picture in a 1:1 chat: Copy image and no Copy text, Pin… with its two choices, the file's acts in
    /// their group, Delete from cache with the rare ones, Report… beside View XML, Delete locally
    func testAPeersPictureInAOneToOneChat() throws {
        let spec = Case(body: "", media: [picture], pins: ChatPinMenu(canPin: true, canShare: true), canReport: true, files: pictureActs)
        XCTAssertEqual(try ids(spec), [
            "bar.reactions", "reply", "forward", "copy.image", "pin", "select", "-", "file.save", "file.share",
            "-", "file.remove", "xml", "report", "-", "delete"
        ])
        XCTAssertEqual(try count(spec), 11)
        let menu = try row(spec).menuEntries
        guard case .item(let pin) = menu.first(where: { $0.id == "pin" }) else { return XCTFail("no pin") }
        XCTAssertEqual(pin.title, "Pin…")
        XCTAssertEqual(pin.children.map(\.id), ["pin.me", "pin.shared"])
        guard case .item(let delete) = menu.first(where: { $0.id == "delete" }) else { return XCTFail("no delete") }
        XCTAssertEqual(delete.title, "Delete locally")
    }

    /// our message with a link: Copy text and Copy link, the first address as written
    func testOwnWordsWithALink() throws {
        let spec = Case(isOwn: true, body: "смотри example.org/menu и https://another.im", canEdit: true, canRetract: true)
        XCTAssertEqual(try ids(spec), ["bar.reactions", "reply", "forward", "edit", "copy", "copy.link", "pin", "select", "-", "xml", "-", "delete"])
        XCTAssertEqual(try count(spec), 9)
        XCTAssertEqual(ChatMessageCopy(message(spec)).link, "example.org/menu")
    }

    /// another's words in a room: no Mention, Message privately or About (the card has them), Hide messages from
    /// ann before Delete; a moderator gets the same one Delete…
    func testAPeersWordsInARoom() throws {
        let spec = Case(isRoom: true, canReport: true, hiding: .offer(nick: "ann"))
        XCTAssertEqual(try ids(spec), [
            "bar.reactions", "reply", "forward", "copy", "pin", "select", "-", "xml", "report", "-", "hide", "-", "delete"
        ])
        XCTAssertEqual(try count(spec), 9)
        let peer = try row(spec)
        guard case .item(let hide) = peer.menuEntries.first(where: { $0.id == "hide" }) else { return XCTFail("no hide") }
        XCTAssertEqual(hide.title, "Hide messages from ann")

        var moderated = spec
        moderated.moderates = true
        let lines = try row(moderated)
        XCTAssertEqual(try count(moderated), 9)
        let deletes = lines.menuEntries.compactMap { if case .item(let item) = $0, item.role == .destructive { item.title } else { nil } }
        XCTAssertEqual(deletes, ["Delete…"])
    }

    // MARK: - Pin, Copy

    /// pinned in a way we may undo: one Unpin, never Unpin for me beside Pin for both
    func testAPinnedMessageHasOneUnpin() throws {
        let undoable = [
            ChatPinMenu(canPin: true, mine: true), ChatPinMenu(canPin: true, mine: true, canShare: true), ChatPinMenu(canPin: true, shared: true, canShare: true)
        ]
        for pins in undoable {
            let lines = try ids(Case(isOwn: true, pins: pins))
            XCTAssertEqual(lines.filter { $0.hasPrefix("pin") || $0.hasPrefix("unpin") }, ["unpin"])
        }
        // pinned by the other side only, which we may not undo: Pin for us
        XCTAssertTrue(try ids(Case(pins: ChatPinMenu(canPin: true, shared: true))).contains("pin"))
        XCTAssertFalse(try ids(Case(pins: ChatPinMenu())).contains("pin"))
    }

    /// what Copy copies: the words; a file's name with no words and no picture; nothing for a captionless picture
    func testCopyFollowsWhatTheMessageHolds() {
        XCTAssertEqual(ChatMessageCopy(message(Case())).text, "мясо хорошее")
        let document: [String: JSONValue] = ["url": "https://files.example.net/a.pdf", "mime": "application/pdf", "name": "a.pdf"]
        let file = ChatMessageCopy(message(Case(body: "", media: [document])))
        XCTAssertEqual(file.text, "a.pdf")
        XCTAssertFalse(file.hasWords)
        XCTAssertNil(file.image)
        let photo = ChatMessageCopy(message(Case(body: "", media: [picture])))
        XCTAssertNil(photo.text)
        XCTAssertEqual(photo.image?.name, "cat.jpg")
        XCTAssertNil(ChatMessageCopy(message(Case(body: "", media: [picture, picture]))).image, "a picture of several: from the viewer")
        XCTAssertNil(ChatMessageCopy(message(Case(body: "без ссылок"))).link)
    }

    // MARK: - The short menus

    /// our failed message: Retry, Send without encryption…; Edit, Copy text; View XML; Delete; no reactions, no views
    func testOurFailedMessageHasItsOwnShortMenu() throws {
        let spec = Case(isOwn: true, failed: true, canEdit: true, canRetry: true, plaintext: true, seen: read)
        XCTAssertEqual(try ids(spec), ["retry", "plaintext", "-", "edit", "copy", "-", "xml", "-", "delete"])
        guard case .item(let delete) = try row(spec).menuEntries.last else { return XCTFail("no delete") }
        XCTAssertEqual(delete.title, "Delete")
    }

    /// too long for the server: a file and a split in Retry's place, each where it can go
    func testOurTooLongMessageOffersAFileAndASplit() throws {
        let rest = ["-", "edit", "copy", "-", "xml", "-", "delete"]
        let both = Case(isOwn: true, failed: true, canEdit: true, asFile: true, parts: 3)
        XCTAssertEqual(try ids(both), ["file", "split"] + rest)
        let titles = try row(both).menuEntries.prefix(2).map { if case .item(let item) = $0 { item.title } else { "" } }
        XCTAssertEqual(titles, ["Send as a file", "Split into 3 messages"])
        XCTAssertEqual(try ids(Case(isOwn: true, failed: true, canEdit: true, asFile: true)), ["file"] + rest)
        XCTAssertEqual(try ids(Case(isOwn: true, failed: true, canEdit: true, parts: 2)), ["split"] + rest)
    }

    /// a hidden sender's folded row: Show, Stop hiding; one shown by Show: Hide and Stop hiding in the menu
    func testAHiddenSendersRowsHaveShowAndStopHiding() throws {
        XCTAssertEqual(try ids(Case(isRoom: true, hiding: .folded, hidden: true)), ["hide.show", "hide.stop"])
        let shown = try ids(Case(isRoom: true, hiding: .shown))
        XCTAssertEqual(Array(shown.suffix(5)), ["-", "hide.fold", "hide.stop", "-", "delete"])
    }

    /// no rule at either end and never two together, whichever groups are left out
    func testTheRulesNeverStandTogether() {
        let tidy = ChatMessageRow.tidy([.separator("a"), .item(KitMenuItem(id: "x", title: "x")), .separator("b"), .separator("c"), .separator("d")])
        XCTAssertEqual(tidy.map(\.id), ["x"])
    }

    // MARK: - Hidden senders' keys

    /// hidden by the occupant id first, else the real JID, else the nick; the nick only names a sender with no
    /// occupant id
    func testAHiddenSenderIsFoundByTheirKeys() {
        let room = "Room@conf.example.org"
        let ann = ChatHiddenSenders.Sender(occupantID: "o1", jid: "Ann@Example.org", nick: "ann")
        XCTAssertEqual(ChatHiddenSenders.keys(room: room, sender: ann), [
            "hide/room@conf.example.org/occ:o1", "hide/room@conf.example.org/jid:ann@example.org", "hide/room@conf.example.org/nick:ann"
        ])
        XCTAssertTrue(ChatHiddenSenders.hidden(["hide/room@conf.example.org/jid:ann@example.org"], room: room, sender: ann))
        XCTAssertFalse(ChatHiddenSenders.hidden(["hide/room@conf.example.org/nick:ann"], room: room, sender: ann))
        let byNick = ChatHiddenSenders.Sender(nick: "ann")
        XCTAssertTrue(ChatHiddenSenders.hidden(["hide/room@conf.example.org/nick:ann"], room: room, sender: byNick))

        let theirs = message(Case(isRoom: true))
        XCTAssertEqual(ChatHiddenSenders.sender(of: theirs, jids: RoomRealJIDs(byNick: ["ann": "ann@example.org"])), ChatHiddenSenders.Sender(jid: "ann@example.org", nick: "ann"))
        XCTAssertNil(ChatHiddenSenders.sender(of: message(Case(isOwn: true, isRoom: true)), jids: RoomRealJIDs()))

        let mark = ChatHidingMark(room: room, keys: ["hide/room@conf.example.org/nick:ann"], shown: [], realJIDs: RoomRealJIDs())
        XCTAssertTrue(mark.veils(theirs))
        let shown = ChatHidingMark(room: room, keys: mark.keys, shown: Set([TackyMessageKey(theirs)].compactMap { $0 }), realJIDs: RoomRealJIDs())
        XCTAssertFalse(shown.veils(theirs))

        // ann left and another took the nick: a message with her occupant id is not from the address behind it now
        let taken = RoomRealJIDs(byNick: ["ann": "bob@example.org"], byOccupantID: ["B": "bob@example.org"])
        XCTAssertEqual(taken.author(occupantID: "A", nick: "ann"), "")
        XCTAssertEqual(taken.author(occupantID: "B", nick: "bobby"), "bob@example.org", "by the id under any nick")
        XCTAssertEqual(taken.author(occupantID: "", nick: "ann"), "bob@example.org", "a room without ids")
    }
}
