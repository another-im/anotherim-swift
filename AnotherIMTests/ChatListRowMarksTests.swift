import SwiftUI
import XCTest
@testable import AnotherIM

/// The marks of a chat list's row: the presence dot, and the network's mark coming late.
@MainActor
final class ChatListRowMarksTests: XCTestCase {
    private func row(_ fields: [String: JSONValue], blocked: Bool = false, env: AppEnvironment? = nil) throws -> ChatListRow {
        let env = env ?? AppEnvironment.makeForTesting(transport: FakeTransport())
        let entry = ChatEntry(.object(["jid": "ann@example.org", "name": "Ann"].merging(fields) { _, new in new }))
        let item = try ChatListItem(owner: BareJID("me@example.net"), entry: entry)
        return ChatListRow(avatars: env.avatars, model: ChatListRowModel(item: item, today: .distantPast, isBlocked: blocked), onAction: { _ in })
    }

    func testTheDotIsAPersonsWhoIsOnline() throws {
        XCTAssertEqual(try row(["presence": "available"]).shownPresence, "available")
        XCTAssertEqual(try row(["presence": "dnd"]).shownPresence, "dnd")
        XCTAssertNil(try row([:]).shownPresence)
        XCTAssertNil(try row(["presence": "offline"]).shownPresence)
        XCTAssertNil(try row(["presence": "available"], blocked: true).shownPresence)
        XCTAssertNil(try row(["presence": "available", "self": true]).shownPresence, "our own chat")
        XCTAssertNil(try row(["presence": "available", "kind": "muc"]).shownPresence, "a group has its own mark there")
    }

    /// only a room that says so is a channel, whatever its network
    func testAChannelIsTheRoomThatSaysSo() throws {
        XCTAssertTrue(try row(["kind": "muc", "channel": true]).entry.isChannel)
        XCTAssertTrue(try row(["jid": "news@telegram.example.org?join", "kind": "muc", "channel": "1"]).entry.isChannel)
        XCTAssertFalse(try row(["kind": "muc", "channel": false]).entry.isChannel)
        XCTAssertFalse(try row(["jid": "book@telegram.example.org?join", "kind": "muc"]).entry.isChannel)
        XCTAssertFalse(try row([:]).entry.isChannel)
    }

    /// a message found in a channel is drawn with the channel's mark, not the group's
    func testAFoundMessagesChannelHasItsMark() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let message = TackyMessage(["id": "m1", "timestamp": 1_700_000_000_000_000, "content": ["type": "text", "body": "the bridge is closed"]])
        let hit = try ChatListMessageHit(owner: BareJID("me@example.net"), chatJID: "news@rooms.example.org?join", message: message)
        func drawn(isChannel: Bool) throws -> Data {
            let row = ChatListMessageHitRow(
                avatars: env.avatars, hit: hit, chatName: "News", isRoom: true, isChannel: isChannel, query: "bridge", today: .distantPast, onOpen: {}
            )
            return try XCTUnwrap(ImageRenderer(content: row.frame(width: 393)).uiImage?.pngData())
        }
        XCTAssertEqual(try drawn(isChannel: true), try drawn(isChannel: true))
        XCTAssertNotEqual(try drawn(isChannel: true), try drawn(isChannel: false))
    }

    /// at every size, a name one word short of its line's end: the mark pushes it over, the row stays as high
    func testTheNetworksMarkLeavesTheRowAsHigh() async throws {
        let api: TackyAPI
        do {
            let (backend, transport) = try await makeBackend()
            transport.answerRequests { _ in [["jid": "late.example.org", "identities": [["category": "gateway", "type": "telegram"]]]] }
            api = TackyAPI(backend: backend)
        }
        defer { TextScale.shared.setStep(TextScale.defaultStep) }
        let names = (4...24).map { String(repeating: "n", count: $0 / 2) + " " + String(repeating: "m", count: $0 / 2) }
        func heights(_ more: [String: JSONValue] = [:]) throws -> [CGFloat] {
            try TextScale.steps.flatMap { step in
                TextScale.shared.setStep(step)
                return try names.map { name in
                    let row = try row(["jid": "ann@late.example.org", "name": .string(name), "last_activity": 1_700_000_000_000_000].merging(more) { $1 })
                        .dynamicTypeSize(TextScale.shared.dynamicTypeSize)
                    return UIHostingController(rootView: row).sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)).height
                }
            }
        }
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        func nameWidth() throws -> CGFloat {
            TextScale.shared.setStep(TextScale.defaultStep)
            let name = try ChatListName(avatars: env.avatars, name: "Ann", peer: BareJID("ann@late.example.org"), account: BareJID("me@example.net"))
            return UIHostingController(rootView: name).sizeThatFits(in: CGSize(width: 393, height: 100)).width
        }
        let bare = try nameWidth()
        let before = try heights()
        let strangers = try heights(["name_source": "carried"])
        let network = await GatewayDomains.shared.network(of: "ann@late.example.org", acc: "me@example.net", api: api)
        XCTAssertEqual(network, .telegram)
        XCTAssertEqual(try nameWidth(), bare + ChatListMarkSlot.width + ChatListMarkSlot.gap, accuracy: 1, "the mark stands before the name")
        XCTAssertEqual(try heights(), before)
        XCTAssertEqual(try heights(["name_source": "carried"]).suffix(names.count), strangers.suffix(names.count), "the address stays at the largest text")
        for (index, step) in TextScale.steps.enumerated() {
            TextScale.shared.setStep(step)
            let count = Set(before[index * names.count ..< (index + 1) * names.count]).count
            XCTAssertLessThanOrEqual(count, SharedStyle.ChatList.nameLines, "one height for a name of one line, one for two")
        }
    }

    /// asked for a secret chat: as high as a row with a message, at the default size
    func testARowAskingForASecretChatIsAsHighAsTheOthers() throws {
        func height(_ fields: [String: JSONValue]) throws -> CGFloat {
            try UIHostingController(rootView: row(fields).dynamicTypeSize(TextScale.shared.dynamicTypeSize))
                .sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)).height
        }
        let plain = try height(["last_message": ["timestamp": 1_700_000_000_000_000, "body": "hi"]])
        XCTAssertEqual(try height(["jid": "ann@example.org/phone", "kind": "secret", "peer": "ann@example.org", "otr_state": "pending"]), plain)
    }

    /// the largest text the app sets: a row is no higher than a name's line and two of the message, as it is under it
    func testARowAtTheLargestTextIsAsHighAsItsLines() throws {
        TextScale.shared.setStep(TextScale.steps[TextScale.steps.count - 1])
        defer { TextScale.shared.setStep(TextScale.defaultStep) }
        XCTAssertTrue(SharedStyle.ChatList.isLargeText)
        func height(_ view: some View) -> CGFloat {
            UIHostingController(rootView: view.dynamicTypeSize(TextScale.shared.dynamicTypeSize))
                .sizeThatFits(in: CGSize(width: 393, height: CGFloat.greatestFiniteMagnitude)).height
        }
        let lines = height(VStack(spacing: SharedStyle.Space.x2) {
            Text(verbatim: "Ann").font(SharedStyle.Fonts.rowTitle)
            Text(verbatim: "a\nb").font(SharedStyle.Fonts.rowPreview)
        }) + 2 * SharedStyle.ChatList.rowPadding
        let message: JSONValue = ["timestamp": 1_700_000_000_000_000, "body": "words enough for more than one line of the row, and then some"]
        let fields: [String: JSONValue] = ["last_activity": 1_700_000_000_000_000, "last_message": message]
        XCTAssertLessThanOrEqual(try height(row(fields)), lines + SharedStyle.Space.x2)
    }
}
