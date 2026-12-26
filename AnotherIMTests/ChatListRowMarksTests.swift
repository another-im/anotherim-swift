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
        func heights() throws -> [CGFloat] {
            try TextScale.steps.flatMap { step in
                TextScale.shared.setStep(step)
                return try names.map { name in
                    let row = try row(["jid": "ann@late.example.org", "name": .string(name), "last_activity": 1_700_000_000_000_000])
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
        let network = await GatewayDomains.shared.network(of: "ann@late.example.org", acc: "me@example.net", api: api)
        XCTAssertEqual(network, .telegram)
        XCTAssertEqual(try nameWidth(), bare + ChatListMarkSlot.width + ChatListMarkSlot.gap, accuracy: 1, "the mark stands before the name")
        XCTAssertEqual(try heights(), before)
        XCTAssertEqual(Set(before).count, TextScale.steps.count, "one height for every name at a size")
    }
}
