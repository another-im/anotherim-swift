import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// A `search services` row: a service, its features and identities.
private func service(_ jid: String, features: [String] = [], category: String = "", type: String = "", name: String = "") -> JSONValue {
    .object([
        "jid": .string(jid), "features": .array(features.map(JSONValue.string)),
        "identities": category.isEmpty ? .array([]) : .array([.object(["category": .string(category), "type": .string(type), "name": .string(name)])])
    ])
}

/// The owner form a fresh room hands out (as in `RoomCreatorTests`).
private let ownerForm: JSONValue = [
    "type": "form",
    "fields": [
        ["var": "FORM_TYPE", "type": "hidden", "value": ["http://jabber.org/protocol/muc#roomconfig"]],
        ["var": "muc#roomconfig_roomname", "type": "text-single", "value": []],
        ["var": "muc#roomconfig_roomdesc", "type": "text-single", "value": []],
        ["var": "muc#roomconfig_membersonly", "type": "boolean", "value": ["0"]],
        ["var": "muc#roomconfig_whois", "type": "list-single", "value": ["moderators"]],
        ["var": "muc#roomconfig_persistentroom", "type": "boolean", "value": ["0"]],
        ["var": "muc#roomconfig_publicroom", "type": "boolean", "value": ["1"]]
    ]
]

/// `ComposeClient.live`: accounts, the roster and recipients, lookups, rooms
/// joined and made, contact requests, directories, gateways and invitations.
@MainActor
final class ComposeLiveTests: XCTestCase {
    private let me = "me@example.org"

    /// The account's connection as `connected`, once the runtime has it.
    private func connect(_ env: AppEnvironment, _ transport: FakeTransport, _ account: String) async throws {
        let runtime = try env.xmppRuntime()
        let bare = try BareJID(account)
        transport.emit("conn", "State", acc: account, ["state": "connected"])
        await waitUntil { await runtime.state(for: bare) == .ready }
    }

    private func expectError<T>(_ work: () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async -> XMPPError? {
        do {
            _ = try await work()
            XCTFail("expected an error", file: file, line: line)
            return nil
        } catch {
            return error as? XMPPError
        }
    }

    func testTheAccountsAreTheEnabledOnesWithTheirConnection() async throws {
        let (env, transport, answers) = try await liveEnvironment(accounts: [me, "work@example.com", "zed@example.net"])
        answers.set("account get") { frame in
            .object(["jid": frame.args["acc"], "enabled": .bool(frame.args["acc"].stringValue != "work@example.com")])
        }
        try await connect(env, transport, me)

        let accounts = try await ComposeClient.live(env).accounts()
        XCTAssertEqual(accounts, [
            Account(jid: me, name: "me", connection: .online),
            Account(jid: "zed@example.net", name: "zed", connection: .offline)
        ])
    }

    func testTheContactsAreTheRosterWithPresencesAndBlocks() async throws {
        let answers = Answers()
        answers["roster get"] = .array([
            ["jid": "me@example.org", "subscription": "both"],
            ["jid": "alice@example.org", "name": "Alice", "subscription": "both", "groups": ["Friends"]],
            ["jid": "bob@example.org", "subscription": "none", "ask": "subscribe"],
            ["jid": "carol@example.org", "subscription": "to"],
            ["jid": "mallory@example.org", "subscription": "from"]
        ])
        answers.set("presence get") { frame in
            switch frame.args["jid"].stringValue {
            case "alice@example.org": ["show": "away", "status": "lunch"]
            case "bob@example.org": ["show": "unavailable", "status": "gone"]
            case "carol@example.org": ["show": "", "status": ""]
            default: .null
            }
        }
        answers["blocking list"] = ["mallory@example.org"]
        let (env, _, _) = try await liveEnvironment(answers)
        let client = ComposeClient.live(env)

        let contacts = try await client.contacts(me)
        var alice = Contact(jid: "alice@example.org", name: "Alice", subscription: .mutual, presence: .away, status: "lunch")
        alice.groups = ["Friends"]
        XCTAssertEqual(contacts, [
            alice,
            Contact(jid: "bob@example.org", name: "", subscription: .none, requested: true, presence: .offline),
            Contact(jid: "carol@example.org", name: "", subscription: .theyShare, presence: .online),
            Contact(jid: "mallory@example.org", name: "", subscription: .weShare, presence: .offline, blocked: true)
        ], "ourselves left out; an offline one's status and an empty one are none")

        answers.refuse("blocking list")
        answers.refuse("presence get")
        let unknown = try await client.contacts(me)
        XCTAssertEqual(unknown.map(\.blocked), [false, false, false, false], "no blocking list: nobody blocked")
        XCTAssertEqual(unknown.map(\.presence), [.offline, .offline, .offline, .offline])

        answers.refuse("roster get", "not-authorized")
        let error = await expectError { try await client.contacts(me) }
        XCTAssertEqual(error, XMPPError(.backend, "not-authorized"))
    }

    func testTheRecipientsAreTheListedChatsThenTheOtherContacts() async throws {
        let answers = Answers()
        answers["chatlist get"] = .array([
            ["jid": "alice@example.org", "name": "Alice", "last_activity": 5],
            ["jid": "club@conference.example.org?join", "name": "Club", "groupchat": true, "autojoin": true],
            ["jid": "invited@conference.example.org?join", "groupchat": true, "invited": true],
            ["jid": "carol@example.org"]
        ])
        answers["roster get"] = .array([
            ["jid": "alice@example.org", "name": "Alice"],
            ["jid": "dave@example.org", "name": "Dave"],
            ["jid": "carol@example.org"],
            ["jid": "mallory@example.org", "name": "Mallory"]
        ])
        answers["blocking list"] = ["mallory@example.org"]
        let (env, _, _) = try await liveEnvironment(answers)

        let recipients = try await ComposeClient.live(env).recipients(me)
        XCTAssertEqual(recipients, [
            Recipient(id: ChatID(account: me, jid: "alice@example.org"), title: "Alice"),
            Recipient(id: ChatID(account: me, jid: "club@conference.example.org"), title: "Club", isRoom: true),
            Recipient(id: ChatID(account: me, jid: "carol@example.org"), title: "carol@example.org"),
            Recipient(id: ChatID(account: me, jid: "dave@example.org"), title: "Dave")
        ], "no invitation, no unlisted row, nobody twice, nobody blocked")
    }

    func testALookupAsksTheirServerThenReadsTheirCard() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)

        answers["vcard fetch"] = ["fn": "  ", "given": "Ada", "family": "Lovelace", "nickname": "ada"]
        let full = try await client.lookup(me, "ada@example.net")
        XCTAssertEqual(full, "Ada Lovelace", "an empty full name gives way to the parts")
        XCTAssertEqual(transport.args("disco", "info")["jid"].stringValue, "example.net")

        answers["vcard fetch"] = ["nickname": "ada"]
        let nick = try await client.lookup(me, "ada@example.net")
        XCTAssertEqual(nick, "ada")

        answers["vcard fetch"] = ["fn": "Ada"]
        let named = try await client.lookup(me, "ada@example.net")
        XCTAssertEqual(named, "Ada")

        answers["vcard fetch"] = [:]
        let blank = try await client.lookup(me, "ada@example.net")
        XCTAssertNil(blank)

        answers.refuse("vcard fetch", "item-not-found")
        let noCard = try await client.lookup(me, "ada@example.net")
        XCTAssertNil(noCard, "no card is no name, not an error")

        answers.refuse("disco info", "remote-server-not-found")
        let error = await expectError { try await client.lookup(me, "ada@example.net") }
        XCTAssertEqual(error, XMPPError(.backend, "remote-server-not-found"))
    }

    func testAContactIsAddedOnlyOnline() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = ComposeClient.live(env)

        let error = await expectError { try await client.addContact(me, "bob@example.org", "Bob") }
        XCTAssertEqual(error?.kind, .offline)
        XCTAssertTrue(transport.calls("roster", "add").isEmpty)

        try await connect(env, transport, me)
        try await client.addContact(me, "bob@example.org", "Bob")
        XCTAssertEqual(transport.args("roster", "add")["jid"].stringValue, "bob@example.org")
        XCTAssertEqual(transport.args("roster", "add")["name"].stringValue, "Bob")
        try await client.addContact(me, "carol@example.org", "")
        XCTAssertEqual(transport.args("roster", "add")["name"], .null, "no name: theirs")
    }

    func testTheDefaultNickAndService() async throws {
        let (env, _, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)

        answers["bookmarks default_nick"] = "Ada"
        let nick = await client.defaultNick(me)
        XCTAssertEqual(nick, "Ada")
        answers.refuse("bookmarks default_nick")
        let none = await client.defaultNick(me)
        XCTAssertEqual(none, "")

        answers["disco items"] = [["jid": "upload.example.org"], ["jid": "Rooms.example.org"]]
        answers.set("disco info") { frame in
            frame.args["jid"].stringValue == "Rooms.example.org"
                ? ["features": [], "forms": [], "identities": [["category": "conference", "type": "text"]]]
                : ["features": [], "forms": [], "identities": [["category": "store", "type": "file"]]]
        }
        let found = await client.defaultService(me)
        XCTAssertEqual(found, "rooms.example.org")

        answers["disco items"] = []
        let guessed = await client.defaultService(me)
        XCTAssertEqual(guessed, "conference.example.org", "none says so: conference.<domain>")
    }

    func testARoomPreviewIsWhatTheRoomSaysOnceFetched() async throws {
        let (env, _, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)
        let room = "club@conference.example.org"

        answers["muc room_info"] = [
            "fetched": true, "jid": "", "name": "Club", "description": "Ours", "occupants": 3,
            "password_protected": true, "members_only": true, "archived": true
        ]
        let full = await client.roomPreview(me, room)
        XCTAssertEqual(full, RoomPreview(
            jid: room, name: "Club", description: "Ours", occupants: 3, passwordProtected: true, membersOnly: true, archived: true
        ), "no jid in the answer: the one asked")

        answers["muc room_info"] = ["fetched": true, "jid": "Club@conference.example.org"]
        let bare = await client.roomPreview(me, room)
        XCTAssertEqual(bare, RoomPreview(jid: "Club@conference.example.org"))

        answers["muc room_info"] = ["fetched": false]
        let unfetched = await client.roomPreview(me, room)
        XCTAssertNil(unfetched, "not answered yet")

        answers.refuse("muc room_info")
        let refused = await client.roomPreview(me, room)
        XCTAssertNil(refused)
    }

    func testTheRoomsAServiceLists() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)
        answers["muc discover_rooms"] = [["jid": "Club@conference.example.org", "name": "Club", "occupants": 4], ["jid": "quiet@conference.example.org"]]

        let rooms = try await client.discoverRooms(me, "conference.example.org")
        XCTAssertEqual(rooms, [
            ListedRoom(jid: "club@conference.example.org", name: "Club", occupants: 4),
            ListedRoom(jid: "quiet@conference.example.org")
        ])
        XCTAssertEqual(transport.args("muc", "discover_rooms")["jid"].stringValue, "conference.example.org")

        answers.refuse("muc discover_rooms", "service-unavailable")
        let error = await expectError { try await client.discoverRooms(me, "conference.example.org") }
        XCTAssertEqual(error, XMPPError(.backend, "service-unavailable"))
    }

    func testJoiningBookmarksReopensAndFollowsTheRoom() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)
        answers["mucsub supported"] = true
        let room = "club@conference.example.org"

        try await client.joinRoom(me, room, "ada", "secret")
        await waitUntil { transport.sentMethods.contains("mucsub subscribe") }
        let bookmark = transport.args("bookmarks", "item")
        XCTAssertEqual(bookmark["autojoin"].boolValue, true)
        XCTAssertEqual(bookmark["nick"].stringValue, "ada")
        XCTAssertEqual(bookmark["password"].stringValue, "secret")
        XCTAssertEqual(transport.args("chatlist", "reopen")["jid"].stringValue, "\(room)?join")
        XCTAssertEqual(transport.args("mucsub", "subscribe")["nick"].stringValue, "ada")

        transport.clear()
        try await client.joinRoom(me, room, "", nil)
        await waitUntil { transport.sentMethods.contains("mucsub subscribe") }
        XCTAssertEqual(transport.args("bookmarks", "item")["nick"], .null)
        XCTAssertEqual(transport.args("bookmarks", "item")["password"], .null)
        XCTAssertEqual(transport.args("mucsub", "subscribe")["nick"].stringValue, "me", "no nick anywhere: the localpart")
    }

    func testAPrivateGroupIsMadeAndWhatFailedAfterIsNoted() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let account = me
        answers.set("muc join") { [transport] frame in
            transport.emit("muc", "RoomCreated", acc: account, ["jid": frame.args["jid"]])
            return ["jid": frame.args["jid"], "nick": frame.args["nick"]]
        }
        answers["muc get_config"] = ownerForm
        answers.refuse("muc affiliation", "not-allowed")
        answers.refuse("omemo set_enabled", "feature-not-implemented")

        let group = NewGroup(account: me, name: "Team", nick: "me", members: ["bob@example.org"])
        let made = try await ComposeClient.live(env).createGroup(group)
        XCTAssertTrue(made.room.hasSuffix("@conference.example.org"), made.room)
        XCTAssertEqual(made.notes, ["bob@example.org: not-allowed", "feature-not-implemented"])
        XCTAssertEqual(transport.args("omemo", "set_enabled")["jid"].stringValue, made.room)
    }

    func testAChannelIsMadeUnderItsOwnAddress() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let account = me
        answers.set("muc join") { [transport] frame in
            transport.emit("muc", "RoomCreated", acc: account, ["jid": frame.args["jid"]])
            return ["jid": frame.args["jid"], "nick": frame.args["nick"]]
        }
        answers["muc get_config"] = ownerForm
        let client = ComposeClient.live(env)

        let channel = NewGroup(account: me, kind: .publicChannel, name: "News", localpart: "news", nick: "me", encrypted: false)
        let made = try await client.createGroup(channel)
        XCTAssertEqual(made, CreatedGroup(room: "news@conference.example.org"))
        XCTAssertTrue(transport.calls("omemo", "set_enabled").isEmpty, "never encrypted")

        answers["omemo set_enabled"] = true
        let group = NewGroup(account: me, name: "Team", nick: "me")
        let encrypted = try await client.createGroup(group)
        XCTAssertEqual(encrypted.notes, [], "encryption turned on")

        do {
            _ = try await client.createGroup(NewGroup(account: me, name: "  ", nick: "me"))
            XCTFail("a nameless group is refused")
        } catch {
            XCTAssertEqual(error as? RoomCreationError, .emptyName, "the group's own refusal, not the wire's")
        }
    }

    func testTheRequestsLeaveOutTheOnesApprovedElsewhere() async throws {
        let (env, transport, answers) = try await liveEnvironment(accounts: [me, "work@example.com"])
        let runtime = try env.xmppRuntime()
        let bare = try BareJID(me)
        transport.emit("roster", "Subscribe", acc: me, ["jid": "bob@example.org", "type": "subscribe", "nick": " Bob "])
        transport.emit("roster", "Subscribe", acc: me, ["jid": "carol@example.org", "type": "subscribe"])
        transport.emit("roster", "Subscribe", acc: me, ["jid": "dave@example.org", "type": "subscribe", "preauth": true])
        await waitUntil { await runtime.subscriptionRequests(for: bare).count == 2 }
        answers["roster get"] = .array([
            ["jid": "carol@example.org", "subscription": "from"],
            ["jid": "bob@example.org", "subscription": "none"],
            ["jid": "eve@example.org", "subscription": "both"]
        ])

        let requests = await ComposeClient.live(env).requests()
        XCTAssertEqual(requests, [ContactRequest(account: me, jid: "bob@example.org", nick: "Bob")])
        let left = await runtime.subscriptionRequests(for: bare)
        XCTAssertEqual(left.keys.map(\.rawValue), ["bob@example.org"], "carol's is forgotten")
    }

    func testTheRequestsChangeWithTheRosterAndTheAccounts() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let changes = Collected(ComposeClient.live(env).requestChanges())
        defer { changes.stop() }
        await settle()

        transport.emit("presence", "Changed", acc: me, ["jid": "bob@example.org"])
        transport.emit("roster", "Subscribe", acc: me, ["jid": "bob@example.org", "type": "subscribe"])
        transport.emit("roster", "Changed", acc: me, ["jid": "bob@example.org", "action": "add"])
        transport.emit("account", "Enabled", acc: me)
        transport.emit("account", "Disabled", acc: me)
        transport.emit("account", "Removed", acc: me)
        await waitUntil { await changes.values.count >= 5 }
        await settle()
        XCTAssertEqual(changes.values.count, 5, "a presence is no request")
    }

    func testAnAnswerIsSentAndTheRequestForgotten() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let runtime = try env.xmppRuntime()
        let bare = try BareJID(me)
        let client = ComposeClient.live(env)
        transport.emit("roster", "Subscribe", acc: me, ["jid": "bob@example.org", "type": "subscribe"])
        transport.emit("roster", "Subscribe", acc: me, ["jid": "carol@example.org", "type": "subscribe"])
        await waitUntil { await runtime.subscriptionRequests(for: bare).count == 2 }

        await client.answer(ContactRequest(account: me, jid: "bob@example.org"), true)
        await client.answer(ContactRequest(account: me, jid: "carol@example.org"), false)
        await client.answer(ContactRequest(account: me, jid: ""), true)
        await settle()
        XCTAssertEqual(transport.sentMethods.filter { $0.hasPrefix("roster ") }, ["roster approve", "roster add", "roster deny"], "no address: nothing sent")
        XCTAssertEqual(transport.args("roster", "approve")["jid"].stringValue, "bob@example.org")
        XCTAssertEqual(transport.args("roster", "deny")["jid"].stringValue, "carol@example.org")
        let left = await runtime.subscriptionRequests(for: bare)
        XCTAssertTrue(left.isEmpty)
    }
}

/// Directories, gateways and invitations.
extension ComposeLiveTests {
    func testPeopleAreFoundInEveryDirectoryOnce() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)
        answers["search services"] = .array([
            service("vjud.example.org", features: ["jabber:iq:search"], category: "directory", type: "user"),
            service("telegram.example.org", features: ["jabber:iq:search"], category: "gateway", type: "telegram"),
            service("", features: ["jabber:iq:search"]),
            service("people.example.org", features: ["jabber:iq:search"]),
            service("blank.example.org", features: ["jabber:iq:search"]),
            service("upload.example.org")
        ])
        answers.set("search form") { frame in
            frame.args["service"].stringValue == "vjud.example.org"
                ? ["fields": [["var": "nick", "type": "text-single", "label": "Nick", "required": false, "value": []]]]
                : ["fields": []]
        }
        answers["search submit"] = ["rows": [
            ["jid": "alice@example.org", "fields": ["fn": "Alice"]],
            ["jid": "alice@example.org", "fields": ["fn": "Alice again"]],
            ["jid": "", "fields": ["fn": "Nobody"]],
            ["jid": "bob@example.org", "fields": ["first": "Bob", "last": "Builder"]],
            ["jid": "carl@example.org", "fields": ["nick": "", "name": "Carl"]],
            ["jid": "dora@example.org"]
        ]]

        let hits = try await client.findPeople(me, "ali")
        XCTAssertEqual(hits, [
            PersonHit(jid: "alice@example.org", name: "Alice"),
            PersonHit(jid: "bob@example.org", name: "Bob Builder"),
            PersonHit(jid: "carl@example.org", name: "Carl"),
            PersonHit(jid: "dora@example.org", name: "")
        ], "each once, the first name field that says something, else first and last")
        XCTAssertEqual(transport.calls("search", "form").map { $0.args["service"].stringValue }, ["vjud.example.org", "people.example.org", "blank.example.org"], "no gateway, no address, no search")
        XCTAssertEqual(transport.calls("search", "submit").count, 1, "a form with nothing to ask is not sent")
        XCTAssertEqual(transport.args("search", "submit")["values"], ["nick": "ali*"])
        XCTAssertEqual(transport.args("search", "submit")["service"].stringValue, "vjud.example.org")

        answers.refuse("search form", "service-unavailable")
        let refused = await expectError { try await client.findPeople(me, "ali") }
        XCTAssertEqual(refused, XMPPError(.backend, "service-unavailable"), "every directory refused: why")

        answers["search services"] = .array([service("upload.example.org")])
        let none = await expectError { try await client.findPeople(me, "ali") }
        XCTAssertEqual(none?.kind, .notFound)
    }

    func testAMatrixIDGoesThroughItsGateway() async throws {
        let (env, _, answers) = try await liveEnvironment()
        answers["search services"] = .array([
            service("matrix.example.org", category: "gateway", type: "matrix", name: "Matrix"),
            service("vjud.example.org", category: "directory", type: "user"),
            service("", category: "gateway", type: "irc")
        ])
        let found = try await ComposeClient.live(env).resolve(me, "@alice:matrix.org")
        XCTAssertEqual(found, ResolvedAddress(jid: "alice%matrix.org@matrix.example.org", network: "Matrix"))
    }

    func testATelegramNameNeedsALinkedGateway() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)

        answers["search services"] = []
        let noGateway = await expectError { try await client.resolve(me, "@bob") }
        XCTAssertEqual(noGateway?.kind, .notFound)

        answers["search services"] = .array([service("telegram.example.org", category: "gateway", type: "telegram")])
        let unlinked = await expectError { try await client.resolve(me, "12345") }
        XCTAssertEqual(unlinked?.kind, .notFound, "a short number is a Telegram id")
        answers["gateway resolve"] = ["ok": false]
        _ = await expectError { try await client.resolve(me, "") }
        XCTAssertEqual(transport.calls("gateway", "resolve").count, 1, "nothing at all is no Telegram id")

        answers["gateway registration"] = ["registered": true]
        answers["gateway translate"] = "bob@telegram.example.org"
        let found = try await client.resolve(me, "@bob")
        XCTAssertEqual(found, ResolvedAddress(jid: "bob@telegram.example.org", network: "Telegram"))
        XCTAssertEqual(transport.args("gateway", "translate")["address"].stringValue, "@bob")
        XCTAssertEqual(transport.args("gateway", "translate")["jid"].stringValue, "telegram.example.org")
    }

    func testAnyOtherAddressIsResolvedByTheDomain() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)
        answers["search services"] = .array([service("sms.example.org", category: "gateway", type: "sms", name: "SMS")])

        answers["gateway resolve"] = ["ok": true, "jid": "37255555555@sms.example.org", "gateway": "sms.example.org", "kind": "sms"]
        let named = try await client.resolve(me, "+372 5555 5555")
        XCTAssertEqual(named, ResolvedAddress(jid: "37255555555@sms.example.org", network: "SMS"), "the gateway's own name")
        XCTAssertEqual(transport.args("gateway", "resolve")["address"].stringValue, "+372 5555 5555")

        answers["gateway resolve"] = ["ok": true, "jid": "37255555555@phone.example.org", "gateway": "phone.example.org", "kind": "phone"]
        let unnamed = try await client.resolve(me, "+372 5555 5555")
        XCTAssertEqual(unnamed.network, "Phone", "an unknown gateway: its kind")

        answers["gateway resolve"] = ["ok": false, "error": "no route"]
        let said = await expectError { try await client.resolve(me, "+372 5555 5555") }
        XCTAssertEqual(said, XMPPError(.notFound, "no route"))

        answers["gateway resolve"] = ["ok": true, "jid": ""]
        let unsaid = await expectError { try await client.resolve(me, "+372 5555 5555") }
        XCTAssertEqual(unsaid?.kind, .notFound)

        answers.refuse("search services", "remote-server-timeout")
        let refused = await expectError { try await client.resolve(me, "+372 5555 5555") }
        XCTAssertEqual(refused, XMPPError(.backend, "remote-server-timeout"))
    }

    func testAnInvitationIsMadeAndFollowed() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = ComposeClient.live(env)
        answers["roster invite"] = "xmpp:me@example.org?roster;preauth=abc"
        answers["roster accept_invite"] = "ada@example.net"

        let link = try await client.invite(me)
        XCTAssertEqual(link, "xmpp:me@example.org?roster;preauth=abc")
        let inviter = try await client.acceptInvite(me, "xmpp:ada@example.net?roster;preauth=xyz")
        XCTAssertEqual(inviter, "ada@example.net")
        XCTAssertEqual(transport.args("roster", "accept_invite")["uri"].stringValue, "xmpp:ada@example.net?roster;preauth=xyz")

        answers.refuse("roster accept_invite", "bad-request")
        let error = await expectError { try await client.acceptInvite(me, "nonsense") }
        XCTAssertEqual(error, XMPPError(.backend, "bad-request"))
        answers.refuse("roster invite", "feature-not-implemented")
        let noInvite = await expectError { try await client.invite(me) }
        XCTAssertEqual(noInvite, XMPPError(.backend, "feature-not-implemented"))
    }
}
