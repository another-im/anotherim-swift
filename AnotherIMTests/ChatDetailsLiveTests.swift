import AnotherFormat
import AnotherModels
import Foundation
import XCTest
@testable import AnotherIM

/// A 1×1 PNG, a picture the avatar encoder can read.
private let onePixel = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII="

/// The room `club` as the backend tells it: we own it, bob is in, carol and dave are members away.
private func answerTheClub(_ answers: Answers) {
    answers["chatlist get"] = [["jid": "club@conference.example.org?join", "name": "Club", "groupchat": true, "muted": true, "notify": "none"]]
    answers["muc my_nick"] = "ada"
    answers["muc my_role"] = "moderator"
    answers["muc my_affiliation"] = "owner"
    answers["muc room_info"] = ["fetched": true, "jid": "club@conference.example.org", "members_only": true, "description": "Ours"]
    answers["muc get_subject"] = "Topic"
    answers["muc occupants"] = [
        ["nick": "ada", "jid": "me@example.org/phone", "role": "moderator", "affiliation": "owner"],
        [
            "nick": "bob", "jid": "bob@example.org/laptop", "role": "participant", "affiliation": "member",
            "caps": ["kick": true, "ban": true, "revoke_voice": true, "make_moderator": true, "revoke_membership": true]
        ],
        ["nick": ""]
    ]
    answers["muc members"] = [
        ["jid": "bob@example.org", "affiliation": "member"],
        ["jid": "carol@example.org", "affiliation": "member", "nick": "carol"],
        ["jid": "Me@example.org", "affiliation": "owner"],
        ["jid": "dave@example.org", "affiliation": "admin", "nick": ""]
    ]
    answers["muc get_list"] = [["jid": "Spam@example.net", "affiliation": "outcast"]]
}

/// `ChatDetailsClient.live`: a contact's and a room's page read from the
/// backend, the events that change it, and each action's frame.
@MainActor
final class ChatDetailsLiveTests: XCTestCase {
    private let me = "me@example.org"
    private var alice: ChatID { ChatID(account: me, jid: "alice@example.org") }
    private var club: ChatID { ChatID(account: me, jid: "club@conference.example.org") }

    private func client(_ env: AppEnvironment) -> ChatDetailsClient {
        ChatDetailsClient.live(env, conversation: ConversationClient.live(env, context: LiveConversations(env)), chatList: ChatListClient.live(env))
    }

    private func connect(_ env: AppEnvironment, _ transport: FakeTransport) async throws {
        let runtime = try env.xmppRuntime()
        let bare = try BareJID(me)
        transport.emit("conn", "State", acc: me, ["state": "connected"])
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

    func testAContactsPageIsTheRosterTheirNamesAndTheirRequest() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "alice@example.org", "name": "Alice"]]
        answers["roster get"] = [["jid": "Alice@example.org", "name": "Ally", "subscription": "both", "ask": "subscribe", "approved": true]]
        answers["nick get"] = "  Alice L  "
        answers["presence get"] = ["show": "away", "status": "lunch"]
        answers["blocking list"] = ["alice@example.org"]
        let (env, transport, _) = try await liveEnvironment(accounts: [me, "work@example.com"], answers)
        let runtime = try env.xmppRuntime()
        let account = try BareJID(me)
        transport.emit("roster", "Subscribe", acc: me, ["jid": "alice@example.org", "type": "subscribe"])
        await waitUntil { await !runtime.subscriptionRequests(for: account).isEmpty }

        let details = await client(env).details(alice)
        XCTAssertTrue(details.otherAccounts)
        XCTAssertNil(details.room)
        let contact = try XCTUnwrap(details.contact)
        XCTAssertTrue(contact.inRoster)
        XCTAssertEqual(contact.rosterName, "Ally")
        XCTAssertEqual(contact.ownName, "Alice L")
        XCTAssertEqual(contact.subscription, .mutual)
        XCTAssertTrue(contact.requested)
        XCTAssertTrue(contact.asksUs)
        XCTAssertTrue(contact.preApproved)
        XCTAssertTrue(contact.blocked)
        XCTAssertEqual(contact.status, "lunch")
    }

    func testAStrangersPageNamesThemFromTheirCardUnlessThatIsTheTitle() async throws {
        let answers = Answers()
        answers["chatlist get"] = [["jid": "alice@example.org", "name": "Alice"]]
        answers["vcard fetch"] = ["fn": " ", "nickname": "Al"]
        let (env, transport, _) = try await liveEnvironment(answers)
        let client = client(env)

        let page = await client.details(alice)
        XCTAssertFalse(page.otherAccounts)
        let stranger = try XCTUnwrap(page.contact)
        XCTAssertFalse(stranger.inRoster)
        XCTAssertEqual(stranger.rosterName, "")
        XCTAssertEqual(stranger.ownName, "Al", "the card's nickname when its name is blank")
        XCTAssertEqual(stranger.subscription, .none)
        XCTAssertFalse(stranger.requested)
        XCTAssertFalse(stranger.asksUs)
        XCTAssertFalse(stranger.blocked)
        XCTAssertNil(stranger.status)

        answers["vcard fetch"] = ["fn": "Alice"]
        let again = await client.details(alice)
        let same = try XCTUnwrap(again.contact)
        XCTAssertNil(same.ownName, "their own name is the title already")

        transport.clear()
        let mine = await client.details(ChatID(account: me, jid: me))
        XCTAssertNil(mine.contact, "our own chat has no contact")
        XCTAssertNil(mine.room)
    }

    func testARoomsPageIsWhatWeMayDoThereAndToWhom() async throws {
        let answers = Answers()
        answerTheClub(answers)
        let (env, _, _) = try await liveEnvironment(answers)

        let details = await client(env).details(club)
        XCTAssertNil(details.contact)
        XCTAssertEqual(details.notify, NotifyLevel.none, "muted with no notifications")
        let room = try XCTUnwrap(details.room)
        XCTAssertEqual(room.description, "Ours")
        XCTAssertEqual(room.subject, "Topic")
        XCTAssertEqual(room.nick, "ada")
        XCTAssertTrue(room.canInvite)
        XCTAssertTrue(room.canChangeSubject)
        XCTAssertTrue(room.canConfigure)
        XCTAssertTrue(room.canSetAvatar)
        XCTAssertTrue(room.canDestroy)
        XCTAssertEqual(room.actions["ada"], [], "nothing on ourselves")
        XCTAssertEqual(room.actions["bob"], [.revokeVoice, .makeModerator, .revokeMembership, .makeAdmin, .makeOwner, .kick, .ban])
        XCTAssertEqual(room.absent, [
            AbsentMember(jid: "dave@example.org", nick: nil, rank: .admin, actions: [.removeAdmin, .makeOwner, .ban]),
            AbsentMember(jid: "carol@example.org", nick: "carol", rank: .member, actions: [.revokeMembership, .makeAdmin, .makeOwner, .ban])
        ], "the present and we are not absent; the higher rank first")
        XCTAssertEqual(room.banned, ["spam@example.net"])
    }

    func testAMembersRoomPageWhenWeAreOnlyAMember() async throws {
        let answers = Answers()
        answerTheClub(answers)
        answers["muc my_role"] = "participant"
        answers["muc my_affiliation"] = "member"
        answers["muc room_info"] = ["fetched": true, "jid": "club@conference.example.org", "members_only": false]
        let (env, transport, _) = try await liveEnvironment(answers)

        let page = await client(env).details(club)
        let room = try XCTUnwrap(page.room)
        XCTAssertEqual(room.absent, [], "an open room we do not run lists no members")
        XCTAssertNil(room.banned, "the ban list is not ours to see")
        XCTAssertFalse(room.canConfigure)
        XCTAssertTrue(transport.calls("muc", "members").isEmpty)
        XCTAssertTrue(transport.calls("muc", "get_list").isEmpty)
    }

    func testTheEventsOfTheChatChangeThePage() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let changes = Collected(client(env).changes(alice))
        defer { changes.stop() }
        await settle()

        let concerning: [(String, String, TackyArgs)] = [
            ("conn", "State", ["state": "connected"]), ("blocking", "Changed", [:]), ("vcard", "Update", [:]),
            ("roster", "Changed", ["jid": "alice@example.org"]), ("presence", "Changed", ["jid": "Alice@example.org/phone"]),
            ("nick", "Changed", [:]), ("roster", "Subscribe", ["jid": "alice@example.org", "type": "subscribe"]),
            ("chatlist", "Item", ["item": ["jid": "alice@example.org"]]), ("notify", "Settings", ["jid": "alice@example.org"]),
            ("omemo", "Enabled", ["jid": "alice@example.org"]), ("omemo", "TrustList", ["jid": "alice@example.org"]),
            ("muc", "Joined", ["jid": "alice@example.org", "nick": "ada"])
        ]
        for (index, (module, name, args)) in concerning.enumerated() {
            transport.emit(module, name, acc: me, args)
            await waitUntil { await changes.values.count == index + 1 }
        }
        transport.emit("roster", "Changed", acc: me, ["jid": "bob@example.org"])
        transport.emit("muc", "Joined", acc: me, ["jid": "club@conference.example.org", "nick": "ada"])
        transport.emit("message", "New", acc: me, ["jid": "alice@example.org", "message": ["timestamp": 1]])
        transport.emit("vcard", "Update", acc: "work@example.com")
        await settle()
        XCTAssertEqual(changes.values.count, concerning.count, "another chat's, another kind and another account's change nothing")
    }

    func testTheRosterActionsWaitForTheConnection() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = client(env)

        let offline = await expectError { try await client.rename(alice, "Ally") }
        XCTAssertEqual(offline, .offline)
        try await connect(env, transport)

        try await client.rename(alice, "Ally")
        XCTAssertEqual(transport.args("roster", "item")["name"].stringValue, "Ally")
        try await client.requestSubscription(alice)
        XCTAssertEqual(transport.calls("roster", "add").count, 1)
        try await client.removeContact(alice)
        XCTAssertEqual(transport.args("roster", "remove")["jid"].stringValue, "alice@example.org")
        XCTAssertEqual(transport.args("message", "clear_history")["chat"].stringValue, "alice@example.org", "#14: the chat goes too")
        XCTAssertEqual(transport.args("chatlist", "close")["jid"].stringValue, "alice@example.org")
        try await client.cancelRequest(alice)
        XCTAssertEqual(transport.args("roster", "unsubscribe")["jid"].stringValue, "alice@example.org")
    }

    func testSharingAnswersTheirRequestAndForgetsIt() async throws {
        let (env, transport, _) = try await liveEnvironment()
        try await connect(env, transport)
        let runtime = try env.xmppRuntime()
        let account = try BareJID(me)
        let client = client(env)

        transport.emit("roster", "Subscribe", acc: me, ["jid": "alice@example.org", "type": "subscribe"])
        await waitUntil { await !runtime.subscriptionRequests(for: account).isEmpty }
        try await client.setSharing(alice, true)
        XCTAssertEqual(transport.calls("roster", "approve").count, 1)
        XCTAssertEqual(transport.calls("roster", "add").count, 1, "and ask for theirs")
        let left = await runtime.subscriptionRequests(for: account)
        XCTAssertTrue(left.isEmpty, "the request is answered")

        try await client.setSharing(alice, false)
        XCTAssertEqual(transport.calls("roster", "deny").count, 1)
    }

    func testBlockingMutingAndNotificationsAreTheChatLists() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)

        try await client.setBlocked(alice, true)
        XCTAssertEqual(transport.args("blocking", "block")["jid"], ["alice@example.org"])
        try await client.setBlocked(alice, false)
        XCTAssertEqual(transport.args("blocking", "unblock")["jid"], ["alice@example.org"])
        await client.mute(alice, .forever)
        XCTAssertEqual(transport.calls("chats", "mute").count, 1)
        await client.setNotify(alice, .all)
        XCTAssertEqual(transport.calls("chats", "unmute").count, 1)

        answers["blocking report"] = "reported"
        try await client.reportSpam(alice)
        XCTAssertEqual(transport.args("blocking", "report")["jid"].stringValue, "alice@example.org")
        XCTAssertEqual(transport.args("blocking", "report")["reason"].stringValue, "spam")
        answers["blocking report"] = "blocked"
        let blockedOnly = await expectError { try await client.reportSpam(alice) }
        XCTAssertEqual(blockedOnly?.kind, .unsupported, "#21: a server that takes no reports only blocks, and that is said")
        answers.refuse("blocking report", "feature-not-implemented")
        let refused = await expectError { try await client.reportSpam(alice) }
        XCTAssertEqual(refused, XMPPError(.backend, "feature-not-implemented"))
    }

    func testEncryptionTheTimerAndThePicture() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answerTheClub(answers)
        let client = client(env)

        try await client.setEncrypted(alice, true)
        XCTAssertEqual(transport.args("omemo", "set_enabled")["value"].boolValue, true)
        answers.refuse("omemo set_enabled", "no keys")
        let refused = await expectError { try await client.setEncrypted(alice, true) }
        XCTAssertEqual(refused, XMPPError(.backend, "no keys"))

        try await client.setEphemeral(alice, 3600)
        XCTAssertEqual(transport.args("ephemeral", "set_timer")["jid"].stringValue, "alice@example.org")
        XCTAssertEqual(transport.args("ephemeral", "set_timer")["seconds"].intValue, 3600)
        try await client.setEphemeral(club, 0)
        XCTAssertEqual(transport.args("ephemeral", "set_timer")["jid"].stringValue, "club@conference.example.org?join", "a room by its wire address")
        answers.refuse("ephemeral set_timer", "not-allowed")
        let timer = await expectError { try await client.setEphemeral(alice, 60) }
        XCTAssertEqual(timer, XMPPError(.backend, "not-allowed"))

        await client.refreshAvatar(alice)
        XCTAssertEqual(transport.args("avatar", "refresh")["jid"].stringValue, "alice@example.org")
        try await client.setRoomAvatar(club, nil)
        XCTAssertEqual(transport.args("muc", "set_avatar")["data"], .null, "none: removed")
        try await client.setRoomAvatar(club, try XCTUnwrap(Data(base64Encoded: onePixel)))
        XCTAssertFalse(transport.args("muc", "set_avatar")["data"].stringValue.isEmpty)
        let unreadable = await expectError { try await client.setRoomAvatar(club, Data("not a picture".utf8)) }
        XCTAssertNotNil(unreadable)
        XCTAssertEqual(transport.calls("muc", "set_avatar").count, 2, "an unreadable picture is not sent")
        answers.refuse("muc set_avatar", "forbidden")
        let forbidden = await expectError { try await client.setRoomAvatar(club, nil) }
        XCTAssertEqual(forbidden, XMPPError(.backend, "forbidden"))
    }

    func testTheSubjectAndOurNickWaitForTheConnection() async throws {
        let (env, transport, _) = try await liveEnvironment()
        let client = client(env)
        let offline = await expectError { try await client.setSubject(club, "New") }
        XCTAssertEqual(offline, .offline)

        try await connect(env, transport)
        try await client.setSubject(club, "New")
        XCTAssertEqual(transport.args("muc", "subject")["body"].stringValue, "New")
        try await client.setNick(club, "ada2")
        XCTAssertEqual(transport.args("bookmarks", "nick")["nick"].stringValue, "ada2")
    }

    func testAnInviteNamesMembersFirstWhereOnlyMembersMayCome() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answerTheClub(answers)
        let client = client(env)

        let failed = await client.invite(club, ["bob@example.org", "Bob@example.org", me, "not an address"])
        XCTAssertEqual(failed, [:])
        XCTAssertEqual(transport.calls("muc", "affiliation").map { $0.args["target"].stringValue }, ["bob@example.org"], "once, and never ourselves")
        XCTAssertEqual(transport.args("muc", "affiliation")["affiliation"].stringValue, "member")
        XCTAssertEqual(transport.calls("muc", "invite").map { $0.args["to"].stringValue }, ["bob@example.org"])

        answers.refuse("muc affiliation", "not-allowed")
        let refused = await client.invite(club, ["carol@example.org"])
        XCTAssertEqual(refused, ["carol@example.org": "not-allowed"])
        XCTAssertEqual(transport.calls("muc", "invite").count, 1, "a refused member is not invited")

        answers["muc my_affiliation"] = "member"
        transport.clear()
        _ = await client.invite(club, ["carol@example.org"])
        XCTAssertTrue(transport.calls("muc", "affiliation").isEmpty, "a member's invite is the room's to admit")
        XCTAssertEqual(transport.calls("muc", "invite").count, 1)
    }

    func testLeavingRemovingAndDestroyingARoom() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answerTheClub(answers)
        let client = client(env)

        await client.leave(club)
        XCTAssertEqual(transport.args("bookmarks", "item")["autojoin"].boolValue, false)

        answers["mucsub subscribed"] = true
        await client.removeRoom(club)
        XCTAssertEqual(transport.calls("bookmarks", "remove").count, 1)
        XCTAssertEqual(transport.calls("mucsub", "unsubscribe").count, 1, "followed: the follow ends")
        XCTAssertEqual(transport.args("message", "clear_history")["chat"].stringValue, "club@conference.example.org?join")
        answers["mucsub subscribed"] = false
        await client.removeRoom(club)
        XCTAssertEqual(transport.calls("mucsub", "unsubscribe").count, 1)

        try await client.destroyRoom(club, "")
        XCTAssertEqual(transport.args("muc", "destroy_room")["reason"], .null)
        try await client.destroyRoom(club, "Done")
        XCTAssertEqual(transport.args("muc", "destroy_room")["reason"].stringValue, "Done")
        answers.refuse("muc destroy_room", "forbidden")
        let refused = await expectError { try await client.destroyRoom(club, "") }
        XCTAssertEqual(refused, XMPPError(.backend, "forbidden"))
    }

    func testMemberActionsAndUnbanning() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        let client = client(env)

        try await client.perform(club, .kick, "bob", "", "spam")
        XCTAssertEqual(transport.args("muc", "kick")["nick"].stringValue, "bob")
        try await client.perform(club, .revokeVoice, "bob", "", nil)
        XCTAssertEqual(transport.args("muc", "role")["role"].stringValue, "visitor")
        try await client.perform(club, .ban, "bob", "Bob@example.org/laptop", nil)
        XCTAssertEqual(transport.args("muc", "affiliation")["target"].stringValue, "bob@example.org")
        XCTAssertEqual(transport.args("muc", "affiliation")["affiliation"].stringValue, "outcast")
        try await client.unban(club, "Spam@example.net")
        XCTAssertEqual(transport.args("muc", "affiliation")["affiliation"].stringValue, "none")
        XCTAssertEqual(transport.args("muc", "affiliation")["target"].stringValue, "spam@example.net")

        let absent = await expectError { try await client.perform(club, .grantVoice, "", "", nil) }
        XCTAssertNotNil(absent, "a role needs someone in the room")
        answers.refuse("muc affiliation", "not-allowed")
        let refused = await expectError { try await client.unban(club, "spam@example.net") }
        XCTAssertEqual(refused, XMPPError(.backend, "not-allowed"))
    }

    func testTheRoomFormIsReadAndOnlyItsChangesSaved() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["muc get_config"] = [
            "title": "Configure", "instructions": "Fill it in",
            "fields": [
                ["var": "muc#roomconfig_roomname", "type": "text-single", "label": "Name", "value": ["Club"], "required": true],
                ["var": "muc#roomconfig_membersonly", "type": "boolean", "label": "Members only", "value": ["0"]],
                ["var": "muc#roomconfig_whois", "type": "list-single", "label": "Who sees addresses", "desc": "Real JIDs", "value": ["moderators"], "options": [["label": "Moderators", "value": "moderators"], ["label": "Anyone", "value": "anyone"]]]
            ]
        ]
        let client = client(env)

        try await client.saveRoomForm(club, ["muc#roomconfig_roomname": ["Other"]])
        XCTAssertTrue(transport.calls("muc", "set_config").isEmpty, "no form read: nothing to answer")

        let form = try await client.roomForm(club)
        XCTAssertEqual(form.title, "Configure")
        XCTAssertEqual(form.instructions, "Fill it in")
        XCTAssertEqual(form.fields.map(\.kind), [.text, .boolean, .listSingle])
        XCTAssertEqual(form.fields.last?.description, "Real JIDs")
        XCTAssertEqual(form.fields.last?.options, [FormField.Option(label: "Moderators", value: "moderators"), FormField.Option(label: "Anyone", value: "anyone")])
        XCTAssertEqual(form.fields.first?.required, true)

        try await client.saveRoomForm(club, ["muc#roomconfig_roomname": ["Club"], "muc#roomconfig_membersonly": ["1"]])
        let fields = transport.args("muc", "set_config")["form"]["fields"].arrayValue
        XCTAssertEqual(transport.args("muc", "set_config")["form"]["type"].stringValue, "submit")
        XCTAssertEqual(fields.first { $0["var"] == "muc#roomconfig_membersonly" }?["value"], ["1"])
        try await client.saveRoomForm(club, ["muc#roomconfig_roomname": ["Other"]])
        XCTAssertEqual(transport.calls("muc", "set_config").count, 1, "saved once: the form is spent")

        answers.refuse("muc get_config", "forbidden")
        let refused = await expectError { try await client.roomForm(club) }
        XCTAssertEqual(refused, XMPPError(.backend, "forbidden"))
    }

    func testARefusedRoomFormSaveKeepsTheForm() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["muc get_config"] = ["fields": [["var": "muc#roomconfig_roomname", "type": "text-single", "value": ["Club"]]]]
        answers.refuse("muc set_config", "not-acceptable")
        let client = client(env)
        _ = try await client.roomForm(club)
        let refused = await expectError { try await client.saveRoomForm(club, ["muc#roomconfig_roomname": ["Other"]]) }
        XCTAssertEqual(refused, XMPPError(.backend, "not-acceptable"))
        _ = await expectError { try await client.saveRoomForm(club, ["muc#roomconfig_roomname": ["Other"]]) }
        XCTAssertEqual(transport.calls("muc", "set_config").count, 2, "kept for another try")
    }

    func testABotsCommandsAreListedAndRunStageByStage() async throws {
        let (env, transport, answers) = try await liveEnvironment()
        answers["adhoc list"] = [["node": "ping", "name": "Ping"], ["node": "status"], ["name": "No node"], ["node": ""]]
        let bot = ChatID(account: me, jid: "bot@example.org")
        let client = client(env)

        let commands = await client.commands(bot)
        XCTAssertEqual(commands, [BotCommand(node: "ping", name: "Ping"), BotCommand(node: "status", name: "status")])
        answers.refuse("adhoc list")
        let none = await client.commands(bot)
        XCTAssertEqual(none, [])

        answers["adhoc execute"] = [
            "sessionid": "s1", "status": "executing", "actions": ["next", "complete"],
            "notes": [["type": "info", "body": "Hello"], ["text": "Plain"], ["type": "warn"]],
            "form": ["title": "Pick", "fields": [["var": "pick", "type": "list-multi"], ["var": "name", "type": "text-single"]]]
        ]
        let first = try await client.runCommand(bot, "ping", nil, nil, [:])
        var args = transport.args("adhoc", "execute")
        XCTAssertEqual(args["node"].stringValue, "ping")
        XCTAssertEqual(args["sessionid"], .null)
        XCTAssertEqual(args["form"], .null)
        XCTAssertEqual(args["values"], .null)
        XCTAssertEqual(first.session, "s1")
        XCTAssertEqual(first.notes, ["Hello", "Plain"])
        XCTAssertEqual(first.actions, ["next", "complete"])
        XCTAssertEqual(first.form?.fields.map(\.variable), ["pick", "name"])
        XCTAssertFalse(first.done)

        answers["adhoc execute"] = ["sessionid": "s2", "status": "canceled"]
        let cancelled = try await client.runCommand(bot, "ping", first, "cancel", ["pick": ["a"]])
        XCTAssertEqual(transport.args("adhoc", "execute")["action"].stringValue, "cancel")
        XCTAssertEqual(transport.args("adhoc", "execute")["values"], .null, "a cancel answers nothing")
        XCTAssertTrue(cancelled.done)

        answers["adhoc execute"] = ["sessionid": "s1", "status": "completed"]
        let done = try await client.runCommand(bot, "ping", first, "complete", ["pick": ["a", "b"], "name": ["Ada", "ignored"], "empty": []])
        args = transport.args("adhoc", "execute")
        XCTAssertEqual(args["sessionid"].stringValue, "s1")
        XCTAssertEqual(args["action"].stringValue, "complete")
        XCTAssertEqual(args["form"]["title"].stringValue, "Pick", "the form as shown goes back")
        XCTAssertEqual(args["values"]["pick"], ["a", "b"])
        XCTAssertEqual(args["values"]["name"], "Ada")
        XCTAssertEqual(args["values"]["empty"], "")
        XCTAssertTrue(done.done)
        XCTAssertNil(done.form)

        answers.refuse("adhoc execute", "bad-request")
        let refused = await expectError { try await client.runCommand(bot, "ping", nil, nil, [:]) }
        XCTAssertEqual(refused, XMPPError(.backend, "bad-request"))
    }
}
