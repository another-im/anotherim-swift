import AnotherFormat
import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// A 1×1 PNG, a picture the avatar layer can read.
private let onePixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="

/// `AccountsClient.live`: the accounts and their connections, each setting's
/// frame, the server page, the sessions, the profile, the gateways and the console.
@MainActor
final class AccountsLiveTests: XCTestCase {
    private let me = "me@example.org"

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

    func testTheListNamesEachAccountByItsNicknameAndConnection() async throws {
        let (env, transport, answers) = try await liveEnvironment(accounts: [me, "work@example.com"])
        answers.set("account get") { frame in
            .object(["jid": frame.args["acc"], "enabled": .bool(frame.args["acc"].stringValue == "me@example.org")])
        }
        answers.set("nick get") { frame in frame.args["acc"].stringValue == "me@example.org" ? "  Ada  " : "" }
        try await connect(env, transport, me)
        let client = AccountsClient.live(env)

        let accounts = try await client.list()
        XCTAssertEqual(accounts, [
            Account(jid: me, name: "Ada", connection: .online),
            Account(jid: "work@example.com", name: "work", connection: .disabled)
        ])

        answers.refuse("account list", "locked")
        let error = await expectError { try await client.list() }
        XCTAssertEqual(error, XMPPError(.backend, "locked"))
    }

    func testEachRuntimeStateIsAConnection() {
        XCTAssertEqual(Account.Connection(XMPPConnectionState.stopped), .offline)
        XCTAssertEqual(Account.Connection(XMPPConnectionState.suspended), .offline)
        XCTAssertEqual(Account.Connection(XMPPConnectionState.connecting), .connecting)
        XCTAssertEqual(Account.Connection(XMPPConnectionState.authenticating), .connecting)
        XCTAssertEqual(Account.Connection(XMPPConnectionState.synchronizing), .synchronizing)
        XCTAssertEqual(Account.Connection(XMPPConnectionState.ready), .online)
        XCTAssertEqual(Account.Connection(XMPPConnectionState.reconnecting(attempt: 2, retryInMilliseconds: 1500)), .reconnecting(retryIn: 1.5))
        XCTAssertEqual(Account.Connection(XMPPConnectionState.failed(XMPPError(.connectionFailed, "no route"))), .failed("no route"))
    }

    func testTheAccountEventsAreChanges() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let changes = Collected(AccountsClient.live(env).changes())
        defer { changes.stop() }
        await settle()

        transport.emit("chatlist", "Changed", acc: me)
        for (module, name) in [
            ("account", "Added"), ("account", "Removed"), ("account", "Enabled"), ("account", "Disabled"), ("conn", "State"),
            ("conn", "AuthError"), ("conn", "ConnError"), ("conn", "Disconnected"), ("nick", "Changed")
        ] {
            transport.emit(module, name, acc: me)
        }
        await waitUntil { await changes.values.count >= 9 }
        await settle()
        XCTAssertEqual(changes.values.count, 9, "the chat list is no account's change")
    }

    func testAnAccountIsEnabledAndDisabledByItsAddress() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = AccountsClient.live(env)
        try await client.setEnabled(me, false)
        XCTAssertEqual(transport.args("account", "disable")["acc"].stringValue, me)
        try await client.setEnabled(me, true)
        XCTAssertEqual(transport.args("account", "enable")["acc"].stringValue, me)

        let error = await expectError { try await client.setEnabled("not an address", true) }
        XCTAssertEqual(error?.kind, .invalidArgument)
    }

    func testTheDetailsOfAnEnabledADisabledAndAnUnknownAccount() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers.set("account get") { frame in
            .object(["jid": frame.args["acc"], "enabled": .bool(true), "websocket_url": "wss://example.org/ws"])
        }
        answers["status get"] = ["emoji": "🌴", "text": "away"]
        env.avatars.start()
        let client = AccountsClient.live(env)

        let details = try await client.details("Me@example.org")
        XCTAssertEqual(details, AccountDetails(account: Account(jid: me, name: "me", connection: .offline), enabled: true, status: "🌴 away", websocketURL: "wss://example.org/ws"))
        XCTAssertEqual(transport.args("avatar", "visible")["jid"].stringValue, me, "our own picture is asked for")

        answers.set("account get") { frame in .object(["jid": frame.args["acc"], "enabled": .bool(false)]) }
        transport.clear()
        let disabled = try await client.details(me)
        XCTAssertEqual(disabled?.status, "")
        XCTAssertEqual(disabled?.account.connection, .disabled)
        XCTAssertTrue(transport.calls("status", "get").isEmpty, "a disabled account's status is not asked")

        let unknown = try await client.details("nobody@example.org")
        XCTAssertNil(unknown)
    }

    func testTheNicknameTheStatusAndTheWebSocket() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = AccountsClient.live(env)

        try await client.setNickname(me, "Ada")
        XCTAssertEqual(transport.args("nick", "set")["nick"].stringValue, "Ada")
        try await client.setStatus(me, "  on a train  ")
        XCTAssertEqual(transport.args("status", "set")["text"].stringValue, "on a train")
        try await client.setStatus(me, "  ")
        XCTAssertEqual(transport.calls("status", "clear").count, 1, "an empty status takes it back")

        transport.clear()
        await client.setWebsocketURL(me, "wss://example.org/ws")
        XCTAssertEqual(transport.args("account", "set")["websocket_url"].stringValue, "wss://example.org/ws")
        XCTAssertEqual(transport.calls("account", "list").count, 1, "the accounts are read again")

        answers.refuse("nick set", "not-allowed")
        let error = await expectError { try await client.setNickname(me, "Ada") }
        XCTAssertEqual(error, XMPPError(.backend, "not-allowed"))
    }

    func testAPasswordIsChangedAtTheServerOrOnlyHere() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = AccountsClient.live(env)

        try await client.setPassword(me, "new secret", true)
        XCTAssertEqual(transport.args("account", "change_password")["password"].stringValue, "new secret")
        XCTAssertEqual(transport.args("account", "set")["password"].stringValue, "new secret")

        transport.clear()
        try await client.setPassword(me, "local", false)
        XCTAssertTrue(transport.calls("account", "change_password").isEmpty)
        XCTAssertEqual(transport.args("account", "set")["password"].stringValue, "local")

        transport.clear()
        answers.refuse("account change_password", "policy-violation")
        let error = await expectError { try await client.setPassword(me, "weak", true) }
        XCTAssertEqual(error, XMPPError(.backend, "policy-violation"))
        XCTAssertTrue(transport.calls("account", "set").isEmpty, "a refused change keeps the old one here")
        let bad = await expectError { try await client.setPassword("not an address", "x", false) }
        XCTAssertEqual(bad?.kind, .invalidArgument)
    }

    func testOurPictureIsPublishedAndTakenBack() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = AccountsClient.live(env)
        XCTAssertNil(client.avatar(me), "none cached")
        XCTAssertNil(client.avatar("not an address"))

        let png = try XCTUnwrap(Data(base64Encoded: onePixel))
        try await client.publishAvatar(me, png)
        XCTAssertEqual(transport.calls("avatar", "publish").count, 1)
        try await client.clearAvatar(me)
        XCTAssertEqual(transport.calls("avatar", "disable").count, 1)

        let unreadable = await expectError { try await client.publishAvatar(me, Data("not a picture".utf8)) }
        XCTAssertEqual(unreadable?.kind, .invalidArgument)
        answers.refuse("avatar disable", "forbidden")
        let refused = await expectError { try await client.clearAvatar(me) }
        XCTAssertEqual(refused, XMPPError(.backend, "forbidden"))
    }

    func testTheHistoryIsClearedAndTheAccountRemovedOrDeleted() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = AccountsClient.live(env)

        try await client.clearHistory(me)
        XCTAssertEqual(transport.args("message", "clear_history")["acc"].stringValue, me)
        XCTAssertEqual(transport.args("message", "clear_history")["chat"], .null, "every chat")

        try await client.remove("nobody@example.org")
        try await client.deleteFromServer("nobody@example.org")
        XCTAssertTrue(transport.calls("account", "remove").isEmpty, "an unknown account is left alone")
        XCTAssertTrue(transport.calls("account", "unregister").isEmpty)

        try await client.remove(me)
        XCTAssertEqual(transport.calls("account", "remove").count, 1)
        try await client.deleteFromServer(me)
        XCTAssertEqual(transport.calls("account", "unregister").count, 1)
        XCTAssertEqual(transport.calls("account", "remove").count, 2, "deleted there, then forgotten here")

        answers.refuse("account unregister", "not-allowed")
        let error = await expectError { try await client.deleteFromServer(me) }
        XCTAssertEqual(error, XMPPError(.backend, "not-allowed"))
        XCTAssertEqual(transport.calls("account", "remove").count, 2, "kept here when the server refuses")
    }

    func testTheBlockedListOnlyWhereTheServerHasOne() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = AccountsClient.live(env)

        answers["blocking supported"] = false
        let unsupported = try await client.blocked(me)
        XCTAssertNil(unsupported)
        answers["blocking supported"] = true
        answers["blocking list"] = ["spam@example.net"]
        let blocked = try await client.blocked(me)
        XCTAssertEqual(blocked, ["spam@example.net"])

        try await client.unblock(me, ["spam@example.net"])
        XCTAssertEqual(transport.args("blocking", "unblock")["jid"], ["spam@example.net"])
        try await client.unblock(me, nil)
        XCTAssertEqual(transport.calls("blocking", "unblock_all").count, 1)

        answers.refuse("blocking list", "service-unavailable")
        let error = await expectError { try await client.blocked(me) }
        XCTAssertEqual(error, XMPPError(.backend, "service-unavailable"))
    }

    func testTheServerOfflineIsItsEndpointPushAndDisco() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers.set("account get") { frame in
            .object(["jid": frame.args["acc"], "enabled": .bool(true), "host": "xmpp.example.org", "port": 5223])
        }
        answers["push supported"] = "supported"
        answers["caps server_identities"] = [["category": "server", "type": "im", "name": "Prosody"]]
        answers["caps server_features"] = ["urn:xmpp:mam:2"]
        let client = AccountsClient.live(env)

        let info = try await client.server(me)
        XCTAssertEqual(info.domain, "example.org")
        XCTAssertEqual(info.endpoint, "xmpp.example.org:5223")
        XCTAssertEqual(info.push, .supported)
        XCTAssertEqual(info.identities, [ServerInfo.Identity(category: "server", type: "im", name: "Prosody")])
        XCTAssertEqual(info.features, ["urn:xmpp:mam:2"])
        XCTAssertEqual(info.software, "")
        XCTAssertEqual(info.connection, [])
        XCTAssertTrue(transport.calls("caps", "software_version").isEmpty, "offline: the server is not asked")
        XCTAssertTrue(transport.calls("account", "server_info").isEmpty)

        answers.set("account get") { frame in .object(["jid": frame.args["acc"], "enabled": .bool(true), "host": "xmpp.example.org"]) }
        answers["push supported"] = "unsupported"
        let hostOnly = try await client.server(me)
        XCTAssertEqual(hostOnly.endpoint, "xmpp.example.org")
        XCTAssertEqual(hostOnly.push, .unsupported)

        answers.set("account get") { frame in .object(["jid": frame.args["acc"], "enabled": .bool(true)]) }
        answers["push supported"] = "maybe"
        let found = try await client.server(me)
        XCTAssertEqual(found.endpoint, "", "found by SRV")
        XCTAssertEqual(found.push, .unknown)

        answers.set("account get") { frame in .object(["jid": frame.args["acc"], "enabled": .bool(true), "websocket_url": "wss://example.org/ws", "host": "x"]) }
        let socket = try await client.server(me)
        XCTAssertEqual(socket.endpoint, "wss://example.org/ws")

        let stranger = try await client.server("nobody@example.org")
        XCTAssertEqual(stranger.endpoint, "", "no record")

        answers.refuse("caps server_features", "timeout")
        let error = await expectError { try await client.server(me) }
        XCTAssertEqual(error, XMPPError(.backend, "timeout"))
        let bad = await expectError { try await client.server("not an address") }
        XCTAssertEqual(bad?.kind, .invalidArgument)
    }

    func testTheServerOnlineHasItsSoftwareAndTheNegotiatedConnection() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["caps software_version"] = ["name": "Prosody", "version": "13.0", "os": "Linux"]
        answers["account server_info"] = ["connection": [
            "transport": "tcp", "direct_tls": true, "host": "xmpp.example.org", "port": 5223, "tls_version": "TLSv1.3",
            "cipher": "TLS13_AES_256_GCM_SHA384", "sasl2": true, "sasl_mechanism": "SCRAM-SHA-256-PLUS", "channel_binding": "tls-exporter",
            "sm": "enabled", "csi": true, "fast": false, "bind2": true, "connected_since": 1_700_000_000
        ]]
        try await connect(env, transport, me)
        let client = AccountsClient.live(env)

        let info = try await client.server(me)
        XCTAssertEqual(transport.args("caps", "software_version")["to"].stringValue, "example.org")
        XCTAssertEqual([info.software, info.version, info.os], ["Prosody", "13.0", "Linux"])
        let facts = Dictionary(info.connection.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(info.connection.map(\.key), ["transport", "tls", "sasl", "sm", "csi", "fast", "bind2", "since"])
        XCTAssertEqual(facts["transport"], "tcp · Direct TLS · xmpp.example.org:5223")
        XCTAssertEqual(facts["tls"], "TLSv1.3 · TLS13_AES_256_GCM_SHA384")
        XCTAssertEqual(facts["sasl"], "SASL2 · SCRAM-SHA-256-PLUS · tls-exporter")
        XCTAssertEqual(facts["sm"], "enabled")
        XCTAssertEqual(facts["csi"], "✓")
        XCTAssertEqual(facts["fast"], "—")
        XCTAssertEqual(facts["since"], Date(timeIntervalSince1970: 1_700_000_000).formatted(date: .abbreviated, time: .shortened))

        answers["account server_info"] = ["connection": [:]]
        answers.refuse("caps software_version", "item-not-found")
        let bare = try await client.server(me)
        XCTAssertEqual(bare.software, "", "a refused version is none")
        XCTAssertEqual(bare.connection.map(\.key), ["sasl", "csi", "fast", "bind2"], "an empty connection says only what it has")
        XCTAssertEqual(bare.connection.first?.value, "SASL")
    }

    func testADeviceLinkIsTheBackendsURI() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["account link_device"] = ["uri": "xmpp:me@example.org?link;token=abc"]
        let client = AccountsClient.live(env)
        let uri = try await client.linkDevice(me)
        XCTAssertEqual(uri, "xmpp:me@example.org?link;token=abc")
        XCTAssertEqual(transport.args("account", "link_device")["acc"].stringValue, me)

        answers.refuse("account link_device", "not-online")
        let error = await expectError { try await client.linkDevice(me) }
        XCTAssertEqual(error, XMPPError(.backend, "not-online"))
    }

    func testTheSessionsAreTheServersClientsElseTheOnlineResources() async throws {
        let (env, _, answers) = try await liveEnvironment()
        answers["clients supported"] = true
        answers["clients list"] = [
            [
                "id": "a", "software": "Conversations", "device": "Pixel", "connected": true, "last_seen": "2026-01-02T03:04:05Z",
                "sessions": [["resource": "r1", "ip": "192.0.2.1"]]
            ],
            ["id": "b", "connected": false, "last_ip": "192.0.2.2", "sessions": [["resource": "phone"]]],
            ["id": "c", "software": ""]
        ]
        answers["presence resources"] = ["r2": [:], "r1": [:]]
        let client = AccountsClient.live(env)

        let clients = await client.sessions(me)
        XCTAssertEqual(clients.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(clients.map(\.name), ["Conversations · Pixel", "phone", "c"])
        XCTAssertEqual(clients.map(\.connected), [true, false, false])
        XCTAssertEqual(clients.map(\.address), ["192.0.2.1", "192.0.2.2", ""])
        XCTAssertEqual(clients.first?.lastSeen, ISO8601DateFormatter().date(from: "2026-01-02T03:04:05Z"))
        XCTAssertNil(clients.last?.lastSeen)

        answers["clients supported"] = false
        let resources = await client.sessions(me)
        XCTAssertEqual(resources, [AccountSession(id: "r1", name: "r1", connected: true), AccountSession(id: "r2", name: "r2", connected: true)])

        answers["clients supported"] = true
        answers.refuse("clients list")
        let fallback = await client.sessions(me)
        XCTAssertEqual(fallback.map(\.id), ["r1", "r2"], "a refused list falls back to the resources")
        answers.refuse("presence resources")
        let none = await client.sessions(me)
        XCTAssertEqual(none, [])
    }

    func testTheProfileIsReadAndSavedWhole() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["vcard get"] = [
            "fn": "Ada Lovelace", "pronouns": "she/her", "desc": "Notes", "email": ["ada@example.org"], "tel": ["+1 555"],
            "url": "https://example.org", "org": "Analytical", "title": "Countess", "locality": "London", "country": "UK",
            "bday": "1815-12-10", "access": "public"
        ]
        let client = AccountsClient.live(env)

        let profile = try await client.profile(me)
        XCTAssertEqual(profile.fullName, "Ada Lovelace")
        XCTAssertEqual(profile.pronouns, "she/her")
        XCTAssertEqual(profile.about, "Notes")
        XCTAssertEqual(profile.emails, ["ada@example.org"])
        XCTAssertEqual(profile.phones, ["+1 555"])
        XCTAssertEqual(profile.website, "https://example.org")
        XCTAssertEqual(profile.organization, "Analytical")
        XCTAssertEqual(profile.title, "Countess")
        XCTAssertEqual(profile.locality, "London")
        XCTAssertEqual(profile.country, "UK")
        XCTAssertEqual(profile.birthday, "1815-12-10")
        XCTAssertTrue(profile.everyone)

        answers["vcard get"] = [:]
        let empty = try await client.profile(me)
        XCTAssertEqual(empty, Profile(), "missing fields are empty, the card for contacts")

        try await client.saveProfile(me, profile)
        let args = transport.args("vcard", "set")
        XCTAssertEqual(args["fn"].stringValue, "Ada Lovelace")
        XCTAssertEqual(args["access"].stringValue, "public")
        XCTAssertEqual(args["email"], ["ada@example.org"])
        XCTAssertEqual(args["desc"].stringValue, "Notes")
        XCTAssertEqual(args["bday"].stringValue, "1815-12-10")
        try await client.saveProfile(me, Profile())
        XCTAssertEqual(transport.args("vcard", "set")["access"].stringValue, "contacts")

        // A level chosen is read back; a change goes to set_visibility, the card's access as contacts for basic.
        answers["vcard visibility"] = "basic"
        let chosen = try await client.profile(me)
        XCTAssertEqual(chosen.visibility, .basic)
        var everyone = profile
        everyone.visibility = .everyone
        try await client.saveProfile(me, everyone)
        XCTAssertEqual(transport.args("vcard", "set_visibility")["level"].stringValue, "public")
        var basic = profile
        basic.visibility = .basic
        try await client.saveProfile(me, basic)
        XCTAssertEqual(transport.args("vcard", "set")["access"].stringValue, "contacts")

        answers.refuse("vcard get", "item-not-found")
        let error = await expectError { try await client.profile(me) }
        XCTAssertEqual(error, XMPPError(.backend, "item-not-found"))
        answers.refuse("vcard set", "not-allowed")
        let refused = await expectError { try await client.saveProfile(me, profile) }
        XCTAssertEqual(refused, XMPPError(.backend, "not-allowed"))
    }

    func testTheGatewaysAreTheServicesThatSayTheyAre() async throws {
        let (env, _, answers) = try await liveEnvironment()
        answers["search services"] = [
            ["jid": "irc.example.org", "identities": [["category": "gateway", "type": "irc", "name": "IRC"]]],
            ["jid": "tg.example.org", "identities": [["category": "gateway", "type": "telegram"]]],
            ["jid": "", "identities": [["category": "gateway", "type": "xmpp"]]],
            ["jid": "pubsub.example.org", "identities": [["category": "pubsub", "type": "service"]]],
            ["jid": "bare.example.org"]
        ]
        answers.set("gateway registration") { frame in ["registered": .bool(frame.args["jid"].stringValue == "irc.example.org")] }
        let client = AccountsClient.live(env)

        let gateways = await client.gateways(me)
        XCTAssertEqual(gateways, [
            Gateway(jid: "irc.example.org", name: "IRC", network: "irc", linked: true),
            Gateway(jid: "tg.example.org", name: "tg.example.org", network: "telegram", linked: false)
        ])

        answers.refuse("search services")
        let none = await client.gateways(me)
        XCTAssertEqual(none, [])
    }

    func testAGatewayIsLinkedRoundByRoundWithTheFormAsShown() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let picture = Data("qr".utf8).base64EncodedString()
        answers["gateway registration"] = [
            "registered": false, "instructions": "Pick a nick",
            "form": ["title": "Sign up", "fields": [
                ["var": "nick", "type": "text-single", "label": "Nick", "required": true],
                ["var": "channels", "type": "list-multi", "label": "Channels", "options": [["label": "Main", "value": "#main"], [:]]]
            ]],
            "media": ["nick": ["data": .string(picture), "type": "image/png"]]
        ]
        let client = AccountsClient.live(env)

        let first = try await client.gatewayStep(me, "irc.example.org")
        XCTAssertFalse(first.linked)
        XCTAssertEqual(first.instructions, "Pick a nick")
        XCTAssertEqual(first.error, "")
        let form = try XCTUnwrap(first.form)
        XCTAssertEqual(form.title, "Sign up")
        XCTAssertEqual(form.fields.map(\.variable), ["nick", "channels"])
        XCTAssertEqual(form.fields.map(\.kind), [.text, .listMulti])
        XCTAssertEqual(form.fields.first?.required, true)
        XCTAssertEqual(form.fields.first?.media, Data("qr".utf8))
        XCTAssertEqual(form.fields.last?.options, [FormField.Option(label: "Main", value: "#main"), FormField.Option(label: "", value: "")])

        answers["gateway register"] = ["registered": false, "error": "Nick taken", "form": ["fields": [["var": "nick", "type": "text-single"]]]]
        let second = try await client.linkGateway(me, "irc.example.org", ["nick": ["ada"], "channels": ["#main", "#dev"]])
        XCTAssertEqual(second.error, "Nick taken")
        XCTAssertEqual(transport.calls("gateway", "registration").count, 1, "the shown form goes back, not a new one")
        var args = transport.args("gateway", "register")
        XCTAssertEqual(args["form"]["instructions"].stringValue, "Pick a nick", "the reply as it came")
        XCTAssertEqual(args["values"]["nick"], "ada")
        XCTAssertEqual(args["values"]["channels"], ["#main", "#dev"], "a multi field keeps every value")

        answers["gateway register"] = ["registered": true]
        let done = try await client.linkGateway(me, "irc.example.org", ["nick": ["ada2"]])
        XCTAssertTrue(done.linked)
        XCTAssertNil(done.form)
        args = transport.args("gateway", "register")
        XCTAssertEqual(args["form"]["error"].stringValue, "Nick taken", "the second round answers the second form")

        _ = try await client.linkGateway(me, "irc.example.org", ["nick": []])
        XCTAssertEqual(transport.calls("gateway", "registration").count, 2, "done: the next link asks again")
        XCTAssertEqual(transport.args("gateway", "register")["values"]["nick"], "", "no value is empty")

        try await client.unlinkGateway(me, "irc.example.org")
        XCTAssertEqual(transport.args("gateway", "unregister")["jid"].stringValue, "irc.example.org")

        answers.refuse("gateway register", "conflict")
        let error = await expectError { try await client.linkGateway(me, "irc.example.org", [:]) }
        XCTAssertEqual(error, XMPPError(.backend, "conflict"))
        answers.refuse("gateway registration", "remote-server-not-found")
        let unreachable = await expectError { try await client.gatewayStep(me, "irc.example.org") }
        XCTAssertEqual(unreachable, XMPPError(.backend, "remote-server-not-found"))
        answers.refuse("gateway unregister", "not-registered")
        let unlinked = await expectError { try await client.unlinkGateway(me, "irc.example.org") }
        XCTAssertEqual(unlinked, XMPPError(.backend, "not-registered"))
    }

    func testTheConsoleIsTheBacklogThenTheAccountsElementsAndOffAtTheEnd() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["account xml_console"] = ["enabled": true, "backlog": [["dir": "out", "ts": 1_700_000_000, "xml": "<presence/>"]]]
        let console = Collected(AccountsClient.live(env).console(me))
        await waitUntil { await console.values.count == 1 }
        XCTAssertEqual(transport.args("account", "xml_console")["enabled"].boolValue, true)

        transport.emit("account", "XmlConsole", acc: "work@example.com", ["dir": "in", "ts": 1, "xml": "<other/>"])
        transport.emit("account", "XmlConsole", acc: me, ["dir": "in", "ts": 1_700_000_001_000, "xml": "<message/>"])
        await waitUntil { await console.values.count == 2 }
        XCTAssertEqual(console.values.map(\.xml), ["<presence/>", "<message/>"], "another account's are not ours")
        XCTAssertEqual(console.values.map(\.outgoing), [true, false])
        XCTAssertEqual(console.values.last?.date, Date(timeIntervalSince1970: 1_700_000_001), "milliseconds")

        console.stop()
        await waitUntil { transport.calls("account", "xml_console").count == 2 }
        XCTAssertEqual(transport.args("account", "xml_console")["enabled"].boolValue, false)
    }

    func testAConsoleStampIsSecondsMillisecondsOrMicroseconds() {
        XCTAssertEqual(ConsoleLine("send", 1_700_000_000, "").date, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertEqual(ConsoleLine("in", 1_700_000_000_500, "").date, Date(timeIntervalSince1970: 1_700_000_000.5))
        XCTAssertEqual(ConsoleLine("in", 1_700_000_000_250_000, "").date, Date(timeIntervalSince1970: 1_700_000_000.25))
        XCTAssertTrue(ConsoleLine("send", 0, "").outgoing)
        XCTAssertFalse(ConsoleLine("recv", 0, "").outgoing)
    }
}
