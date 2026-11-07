import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// `ContactsClient.live`: every roster read through New Chat's client, the
/// changes that call for a new reading, and the writes it passes on.
@MainActor
final class ContactsLiveTests: XCTestCase {
    private let me = "me@example.org"

    private func client(_ env: AppEnvironment) -> ContactsClient {
        let conversation = ConversationClient.live(env, context: LiveConversations(env))
        let details = ChatDetailsClient.live(env, conversation: conversation, chatList: ChatListClient.live(env))
        return ContactsClient.live(env, compose: ComposeClient.live(env), details: details)
    }

    func testEveryEnabledAccountsRosterInTheAccountsOrder() async throws {
        let answers = Answers()
        answers.set("roster get") { frame in
            frame.args["acc"].stringValue == "me@example.org"
                ? [["jid": "alice@example.org", "name": "Alice", "subscription": "both"]]
                : [["jid": "boss@example.com", "subscription": "to"]]
        }
        let (env, _, _) = try await liveEnvironment(accounts: [me, "work@example.com"], answers)

        let rosters = try await client(env).contacts()
        XCTAssertEqual(rosters, [
            AccountContacts(account: "me@example.org", contacts: [Contact(jid: "alice@example.org", name: "Alice")]),
            AccountContacts(account: "work@example.com", contacts: [Contact(jid: "boss@example.com", name: "", subscription: .theyShare)])
        ])

        answers.refuse("roster get", "not-authorized")
        do {
            _ = try await client(env).contacts()
            XCTFail("a refused roster throws")
        } catch {
            XCTAssertEqual(error as? XMPPError, XMPPError(.backend, "not-authorized"))
        }
    }

    func testTheRequestsAreNewChatsOwn() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let runtime = try env.xmppRuntime()
        let bare = try BareJID(me)
        transport.emit("roster", "Subscribe", acc: me, ["jid": "bob@example.org", "type": "subscribe", "nick": "Bob"])
        await waitUntil { await runtime.subscriptionRequests(for: bare).count == 1 }

        let requests = await client(env).requests()
        XCTAssertEqual(requests, [ContactRequest(account: me, jid: "bob@example.org", nick: "Bob")])
    }

    func testEachChangeOfPeopleOrAccountsCallsForAReading() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let changes = Collected(client(env).changes())
        defer { changes.stop() }
        await settle()

        let relevant: [(event: String, args: TackyArgs)] = [
            ("roster Changed", ["jid": "bob@example.org"]),
            ("roster Subscribe", ["jid": "bob@example.org", "type": "subscribe"]),
            ("presence Changed", ["jid": "bob@example.org"]),
            ("blocking Changed", ["list": []]),
            ("conn State", ["state": "connected"]),
            ("account Added", [:]),
            ("account Enabled", [:]),
            ("account Disabled", [:]),
            ("account Removed", [:])
        ]
        for (index, event) in relevant.enumerated() {
            let name = event.event.split(separator: " ").map(String.init)
            transport.emit("chatlist", "Changed", acc: me)
            transport.emit(name[0], name[1], acc: me, event.args)
            await waitUntil { await changes.values.count >= index + 1 }
        }
        await settle()
        XCTAssertEqual(changes.values.count, relevant.count, "a chat list change is none of the contacts'")
    }

    func testTheWritesGoThroughTheDetailsAndTheGroupsAlone() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let contacts = client(env)
        let bob = ChatID(account: me, jid: "bob@example.org")

        try await contacts.setGroups(bob, ["Friends", "Work"])
        let item = transport.args("roster", "item")
        XCTAssertEqual(item["jid"].stringValue, "bob@example.org")
        XCTAssertEqual(item["groups"], ["Friends", "Work"])
        XCTAssertEqual(item["name"], .null, "the name stays")

        try await contacts.setBlocked(bob, true)
        XCTAssertEqual(transport.args("blocking", "block")["jid"], ["bob@example.org"])
        await contacts.refreshAvatar(bob)
        await waitUntil { transport.sentMethods.contains("avatar refresh") }
    }
}
