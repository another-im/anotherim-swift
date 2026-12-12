import Foundation
import XCTest
@testable import AnotherIM

/// MUC2 rooms and voice channels over libtacky 1.3 (TACKY-MIGRATION.md §10):
/// the `muc2`, `muc2voice` and new `groupcall` frames folded into the app's
/// events, the chat row's and the call invite's new fields, the frames the
/// TackyAPI calls send, the rules (channel order, the list's grouping, an
/// invite link, a slug, a knock, who is in a voice channel) and the two
/// stores' handling of events. Written blind, 2026-11-23: the first Mac run
/// is these tests' first run.
final class Muc2Tests: XCTestCase {
    private let account = "me@example.org"

    private func kind(_ module: String, _ name: String, _ args: [String: JSONValue]) -> XMPPEventKind {
        var all = args
        all["acc"] = .string(account)
        return XMPPEvent(TackyEvent(module: module, name: name, args: .object(all))).kind
    }

    private func muc2(_ module: String, _ name: String, _ args: [String: JSONValue]) -> Muc2Event? {
        if case .muc2(let event) = kind(module, name, args) { return event }
        return nil
    }

    private func call(_ name: String, _ args: [String: JSONValue]) -> GroupCallEvent? {
        if case .groupCall(let event) = kind("groupcall", name, args) { return event }
        return nil
    }

    private func entry(_ fields: [String: JSONValue]) -> ChatEntry {
        ChatEntry(.object(fields))
    }

    // MARK: - Events

    func testMuc2EventsAreTypedAndTheRoomNormalised() {
        XCTAssertEqual(muc2("mux", "<RoomChanged>", ["room": "Team@Muc2.example"]), .roomChanged(room: "team@muc2.example", gone: false))
        XCTAssertEqual(muc2("mux", "RoomChanged", ["room": "team@muc2.example", "gone": true]), .roomChanged(room: "team@muc2.example", gone: true))
        XCTAssertEqual(
            muc2("mux", "ChannelsChanged", ["room": "team@muc2.example", "changed": ["voice.team@muc2.example"], "removed": []]),
            .channelsChanged(room: "team@muc2.example", changed: ["voice.team@muc2.example"], removed: [])
        )
        XCTAssertEqual(
            muc2("mux", "PermissionsChanged", ["room": "team@muc2.example", "allow": ["view", "send"], "version": "7", "until": 0]),
            .permissionsChanged(room: "team@muc2.example", channel: "team@muc2.example", allow: ["view", "send"], version: "7", until: 0),
            "no channel: the lobby's, named by the room"
        )
        XCTAssertEqual(
            muc2("mux", "PermissionsChanged", ["room": "team@muc2.example", "channel": "news.team@muc2.example", "allow": ["view"]]),
            .permissionsChanged(room: "team@muc2.example", channel: "news.team@muc2.example", allow: ["view"], version: "", until: 0)
        )
        XCTAssertEqual(
            muc2("mux", "Joined", ["room": "team@muc2.example", "nick": "me", "occupant_id": "occ1"]),
            .joined(room: "team@muc2.example", nick: "me", occupantID: "occ1")
        )
        XCTAssertEqual(muc2("mux", "Left", ["room": "team@muc2.example"]), .left(room: "team@muc2.example"))
        XCTAssertEqual(
            muc2("mux", "JoinRefused", ["room": "team@muc2.example", "condition": "registration-required", "app": "approval-required"]),
            .joinRefused(room: "team@muc2.example", condition: "registration-required", app: "approval-required", text: "")
        )
        XCTAssertEqual(
            muc2("muxvoice", "Moved", ["jid": "voice.team@muc2.example", "to": "afk.team@muc2.example", "by": "occ9"]),
            .voiceMoved(channel: "voice.team@muc2.example", to: "afk.team@muc2.example")
        )
        XCTAssertEqual(muc2("muxvoice", "Moved", ["jid": "voice.team@muc2.example"]), .voiceMoved(channel: "voice.team@muc2.example", to: ""))
    }

    func testAnUnknownMuc2EventIsOther() {
        XCTAssertEqual(kind("mux", "SomethingNew", ["room": "team@muc2.example"]), .other)
    }

    func testAVoiceChannelsStateIsTypedWithItsMembersVoiceRows() throws {
        let event = try XCTUnwrap(call("State", [
            "jid": "voice.team@muc2.example", "chat": "", "kind": "muxvoice", "phase": "live", "count": 2,
            "camera": false, "video": false, "hosted": false, "since": 1, "reason": "", "warning": "", "e2ee": "none", "muted": true,
            "voice": [
                "occupant_id": "me1", "self_mute": true, "self_deaf": false, "camera": false, "screen": false, "hand": false,
                "server_mute": false, "server_deaf": false, "speaker": true, "since": 1
            ],
            "participants": [[
                "nick": "ann", "jid": "", "joined": true, "leg": "active", "reason": "", "stream": "", "video": false, "warning": "",
                "occupant_id": "ann1", "watching": true, "screen": "scr-ann",
                "voice": [
                    "occupant_id": "ann1", "self_mute": false, "self_deaf": true, "camera": true, "screen": true, "hand": true,
                    "server_mute": true, "server_deaf": false, "speaker": true, "since": 1
                ]
            ]]
        ]))
        guard case .state(let state) = event else { return XCTFail("not a state: \(event)") }
        XCTAssertEqual(state.kind, "muxvoice")
        XCTAssertEqual(state.e2ee, "none")
        XCTAssertEqual(state.muted, true)
        XCTAssertEqual(state.voice?.occupantId, "me1")
        XCTAssertEqual(state.participants.first?.voice?.hand, true)
        XCTAssertEqual(state.participants.first?.watching, true)
        XCTAssertTrue(event.concerns(chat: "voice.team@muc2.example"))

        let occupants = Muc2Rules.occupants(of: state, you: "You")
        XCTAssertEqual(occupants.map(\.occupantID), ["ann1", "me1"])
        XCTAssertEqual(occupants[0].nick, "ann")
        XCTAssertTrue(occupants[0].deafened && occupants[0].muted && occupants[0].serverMute && occupants[0].camera && occupants[0].screen && occupants[0].hand)
        XCTAssertTrue(occupants[0].watching)
        XCTAssertEqual(occupants[0].stream, "scr-ann")
        XCTAssertTrue(occupants[1].isSelf)
        XCTAssertEqual(occupants[1].nick, "You", "our own row, named by nobody before")
    }

    func testOurOwnRowKeepsTheNickTheLastListGaveIt() throws {
        let event = try XCTUnwrap(call("State", [
            "jid": "voice.team@muc2.example", "kind": "muxvoice", "phase": "joining", "participants": [],
            "voice": ["occupant_id": "me1"]
        ]))
        guard case .state(let state) = event else { return XCTFail("not a state") }
        let before = [Muc2VoiceOccupant(occupantID: "me1", nick: "mynick")]
        XCTAssertEqual(Muc2Rules.occupants(of: state, before: before, you: "You").map(\.nick), ["mynick"])
        // Ended: we are out, our row with us.
        var ended = state
        ended.phase = "ended"
        XCTAssertTrue(Muc2Rules.occupants(of: ended, before: before, you: "You").isEmpty)
    }

    func testStreamWatchAndScreenShareAreTyped() throws {
        let watch = try XCTUnwrap(call("StreamWatch", [
            "jid": "voice.team@muc2.example", "kind": "muxvoice", "nick": "ann", "occupant_id": "ann1", "stream": "scr", "watching": 1
        ]))
        guard case .streamWatch(let args) = watch else { return XCTFail("not a watch") }
        XCTAssertEqual(args.occupantId, "ann1")
        XCTAssertTrue(args.watching)
        XCTAssertEqual(args.stream, "scr")
        let share = try XCTUnwrap(call("ScreenShare", [
            "jid": "voice.team@muc2.example", "kind": "muxvoice", "nick": "ann", "peer": "", "sid": "ann1", "enabled": true, "self": false
        ]))
        guard case .screenShare(let shared) = share else { return XCTFail("not a share") }
        XCTAssertTrue(shared.enabled)
        XCTAssertFalse(shared.self_)
    }

    func testAMujiStateChangesNoRoomState() throws {
        var state = RoomState(room: "room@conf.x", account: "me@example.org")
        let event = try XCTUnwrap(call("State", ["jid": "room@conf.x", "chat": "room@conf.x", "phase": "idle", "participants": []]))
        XCTAssertFalse(state.apply(event))
    }

    func testAVoiceWarningIsSaidInTheAppsWords() {
        XCTAssertEqual(Muc2Rules.voiceWarning(code: "channel-full"), "The voice channel is full")
        XCTAssertEqual(Muc2Rules.voiceWarning(code: "sfu-down"), "Voice is unavailable right now")
        XCTAssertNil(Muc2Rules.voiceWarning(code: "item-not-found"), "libtacky's own words for the rest")
    }

    // MARK: - Rows

    func testAChatRowSaysItsMuc2RoomAndKind() {
        let lobby = entry(["jid": "team@muc2.example?join", "kind": "muc", "groupchat": true, "mux_room": "team@muc2.example", "mux_kind": "text"])
        let channel = entry(["jid": "dev.team@muc2.example?join", "kind": "muc", "groupchat": true, "mux_room": "team@muc2.example", "mux_kind": "text"])
        let plain = entry(["jid": "room@conf.example?join", "kind": "muc", "groupchat": true])
        XCTAssertTrue(lobby.isMuc2 && lobby.isMuc2Lobby)
        XCTAssertTrue(channel.isMuc2)
        XCTAssertFalse(channel.isMuc2Lobby)
        XCTAssertEqual(channel.muc2Kind, "text")
        XCTAssertFalse(plain.isMuc2)
        XCTAssertEqual(plain.muc2Room, "")
    }

    func testAVoiceChannelsInviteSaysSo() throws {
        let row = TackyMessage(["timestamp": 1, "id": "m1", "content": [
            "type": "call_invite", "room": "voice.team@muc2.example", "inviter": "ann@example.org", "state": "pending", "voice": true
        ]])
        let invite = try XCTUnwrap(row.callInvite)
        XCTAssertTrue(invite.voice)
        XCTAssertEqual(invite.room, "voice.team@muc2.example")
        let plain = TackyMessage(["timestamp": 2, "id": "m2", "content": ["type": "call_invite", "room": "call@conf.x", "state": "pending"]])
        XCTAssertEqual(plain.callInvite?.voice, false)
    }

    // MARK: - Frames

    func testTheMuc2CallsSendTheSchemasFrames() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "mux join": return ["room": "team@muc2.example", "nick": "me", "permissions": ["allow": ["view", "send"]]]
            case "muxvoice watch": return [["occupant_id": "ann1", "nick": "ann", "self_mute": true]]
            default: return ""
            }
        }
        let joined = try await api.muc2Join(account, room: "team@muc2.example", token: "T0K", nick: "")
        XCTAssertEqual(transport.last("mux", "join")?.args, ["acc": .string(account), "room": "team@muc2.example", "token": "T0K"])
        XCTAssertEqual(joined.permissions?.allow, ["view", "send"])

        let rows = try await api.muc2VoiceWatch(account, jid: "voice.team@muc2.example")
        XCTAssertEqual(rows.first?.selfMute, true)
        XCTAssertEqual(rows.first?.nick, "ann")

        try await api.groupcallWatchStream(account, room: "voice.team@muc2.example", occupantID: "ann1", on: true)
        XCTAssertEqual(
            transport.last("groupcall", "watch_stream")?.args,
            ["acc": .string(account), "enabled": 1, "jid": "voice.team@muc2.example", "occupant_id": "ann1"]
        )
        try await api.muc2VoiceModerate(account, jid: "voice.team@muc2.example", occupantID: "ann1", action: "server_mute", value: true, media: "camera")
        XCTAssertEqual(
            transport.last("muxvoice", "moderate")?.args,
            ["acc": .string(account), "action": "server_mute", "jid": "voice.team@muc2.example", "occupant_id": "ann1", "media": "camera", "value": 1]
        )
        try await api.muc2VoiceSetDeafen(account, jid: "voice.team@muc2.example", on: true)
        XCTAssertEqual(transport.last("muxvoice", "set_deafen")?.args["enabled"], 1)
        try await api.groupcallSetMute(account, room: "voice.team@muc2.example", muted: true)
        XCTAssertEqual(transport.last("groupcall", "set_mute")?.args["enabled"], 1)
    }

    func testACallInvitesJoinNamesItsRowByMessageID() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { _ in "" }
        try await api.groupcallJoin(account, chat: "ann@example.org", messageID: "m7", video: false)
        let frame = try XCTUnwrap(transport.last("groupcall", "join"))
        XCTAssertEqual(frame.args["message_id"], "m7")
        XCTAssertTrue(frame.args["timestamp"].isNull, "libtacky 1.3 took -timestamp off every method")
    }

    // MARK: - Rules

    private func channel(_ jid: String, _ name: String, kind: String = "text", position: Int, category: String? = nil) -> TackyTypes.MuxChannel {
        TackyTypes.MuxChannel(category: category, jid: jid, kind: kind, name: name, position: position)
    }

    func testChannelsGoByTheirCategorysFirstPlaceThenPosition() {
        let list = [
            channel("c@x", "random", position: 3),
            channel("v@x", "lounge", kind: "voice", position: 1, category: "Voice"),
            channel("a@x", "general", position: 0),
            channel("w@x", "games", kind: "voice", position: 4, category: "Voice")
        ]
        XCTAssertEqual(Muc2Rules.channelOrder(list).map(\.jid), ["a@x", "c@x", "v@x", "w@x"])
        XCTAssertEqual(Muc2Rules.sections(list).map(\.category), ["", "Voice"])
    }

    func testAnInviteLinksTokenIsRead() {
        XCTAssertEqual(Muc2Rules.tokenOfLink("xmpp:team@muc2.example?join;password=abc")?.token, "abc")
        XCTAssertEqual(Muc2Rules.tokenOfLink(" https://join.example/i#xmpp:Team%40muc2.example?join;password=a%2Bb ")?.room, "Team@muc2.example")
        XCTAssertEqual(Muc2Rules.tokenOfLink("https://join.example/i#xmpp:team@muc2.example?join;password=a%2Bb")?.token, "a+b")
        XCTAssertNil(Muc2Rules.tokenOfLink("xmpp:team@muc2.example?join"))
        XCTAssertNil(Muc2Rules.tokenOfLink("team@muc2.example"))
    }

    func testASlugIsMadeFromAName() {
        XCTAssertEqual(Muc2Rules.slug(of: "Общий чат"), "obshchiy-chat")
        XCTAssertEqual(Muc2Rules.slug(of: "Café & Friends!"), "cafe-friends")
        XCTAssertEqual(Muc2Rules.slug(of: "!!!"), "")
        XCTAssertEqual(Muc2Rules.slug(of: String(repeating: "a", count: 40)).count, 32)
    }

    func testOnlyApprovalRequiredIsAKnock() {
        XCTAssertTrue(Muc2Rules.isKnock(condition: "registration-required", app: "approval-required"))
        XCTAssertFalse(Muc2Rules.isKnock(condition: "registration-required", app: ""))
        XCTAssertFalse(Muc2Rules.isKnock(condition: "forbidden", app: "approval-required"))
    }

    @MainActor
    func testARoomIsOneRowWithItsNewestChannelsMessageAndALoudChannelsUnread() async throws {
        let owner = try BareJID(account)
        func item(_ jid: String, room: String = "team@muc2.example", at: Int, unread: Int = 0, pinned: Int = 0, muted: Bool = false) -> ChatListItem {
            var fields: [String: JSONValue] = [
                "jid": .string("\(jid)?join"), "kind": "muc", "groupchat": true, "mux_room": .string(room),
                "last_activity": .number(Double(at)), "unread": .number(Double(unread)), "pinned": .number(Double(pinned)), "name": .string(jid)
            ]
            if muted { fields["muted"] = true; fields["muted_until"] = "never" }
            return ChatListItem(owner: owner, entry: entry(fields))
        }
        let other = ChatListItem(owner: owner, entry: entry(["jid": "ann@example.org", "kind": "chat"]))
        let rows = [
            item("dev.team@muc2.example", at: 30, unread: 2), other, item("team@muc2.example", at: 10, unread: 1),
            item("noise.team@muc2.example", at: 20, unread: 5, muted: true), item("pin.team@muc2.example", at: 40, pinned: 1)
        ]
        var source = Muc2Rules.GroupingSource()
        source.name = { _, _ in "Team" }
        source.muted = { $0.entry.isMuted() }
        source.channels = { _ in [
            self.channel("team@muc2.example", "general", position: 0),
            self.channel("dev.team@muc2.example", "dev", position: 1)
        ] }
        let lines = Muc2Rules.group(rows, owner: owner, source: source)
        XCTAssertEqual(lines.map(\.id), [
            "\(account)|muc2|team@muc2.example",
            "\(account)|ann@example.org",
            "\(account)|pin.team@muc2.example?join"
        ], "the room where its newest row stood, a pinned channel in its own place")
        guard case .head(let head) = lines[0] else { return XCTFail("no head") }
        XCTAssertEqual(head.name, "Team")
        XCTAssertEqual(head.newest.id, "\(account)|dev.team@muc2.example?join")
        XCTAssertEqual(head.from, "dev", "by the room's list")
        XCTAssertEqual(head.unread, 3)
        XCTAssertEqual(head.mutedUnread, 5)
        XCTAssertEqual(Muc2Rules.channelName(rows[2], room: "team@muc2.example", roomName: "Team", channels: nil), "", "the lobby")
    }

    // MARK: - Stores

    @MainActor
    func testTheStoreFollowsMembershipAndPermissionsFromEvents() async throws {
        let owner = try BareJID(account)
        let store = Muc2Store(runtime: nil)
        XCTAssertFalse(store.isMember(owner, "team@muc2.example"))
        store.apply(.joined(room: "team@muc2.example", nick: "me", occupantID: "o"), owner: owner)
        XCTAssertTrue(store.isMember(owner, "Team@muc2.example"))
        store.apply(.permissionsChanged(room: "team@muc2.example", channel: "team@muc2.example", allow: ["invite"], version: "1", until: 0), owner: owner)
        XCTAssertEqual(store.can(owner, "team@muc2.example", "invite"), true)
        XCTAssertEqual(store.can(owner, "team@muc2.example", "manage-channels"), false)
        store.apply(.left(room: "team@muc2.example"), owner: owner)
        XCTAssertFalse(store.isMember(owner, "team@muc2.example"))
        XCTAssertNil(store.permissions(owner, "team@muc2.example"), "our permissions go with the membership")

        store.apply(.joinRefused(room: "k@muc2.example", condition: "registration-required", app: "approval-required", text: ""), owner: owner)
        XCTAssertFalse(store.isKnocked(owner, "k@muc2.example"), "a knock is filed by the join's answer, not the event alone")
    }

    @MainActor
    func testTheStoreNamesARoomFromItsLobbyRow() async throws {
        let owner = try BareJID(account)
        let store = Muc2Store(runtime: nil)
        store.setRows([
            entry(["jid": "dev.team@muc2.example?join", "name": "Team · dev", "mux_room": "team@muc2.example"]),
            entry(["jid": "ann@example.org", "name": "Ann"])
        ], owner: owner)
        XCTAssertEqual(store.rowsOf(owner, "team@muc2.example").count, 1)
        XCTAssertEqual(store.roomName(owner, "team@muc2.example"), "Team")
        XCTAssertEqual(Muc2Rules.channelName(rowName: "Team · dev", jid: "dev.team@muc2.example", roomName: "Team"), "dev")
    }

    @MainActor
    func testTheVoiceStoreFollowsOurCallAndWhoIsIn() async throws {
        let owner = try BareJID(account)
        let voice = Muc2VoiceStore(runtime: nil)
        func state(_ phase: String) -> TackyTypes.GroupcallStateEvent? {
            TackyEvent(module: "groupcall", name: "State", args: [
                "acc": .string(account), "jid": "voice.team@muc2.example", "kind": "muxvoice", "phase": .string(phase),
                "e2ee": "none", "voice": ["occupant_id": "me1", "self_deaf": true, "hand": true],
                "participants": [["nick": "ann", "voice": ["occupant_id": "ann1"]]]
            ]).decode(TackyTypes.GroupcallStateEvent.self)
        }
        voice.apply(try XCTUnwrap(state("live")), owner: owner)
        XCTAssertTrue(voice.isInCall(owner, "voice.team@muc2.example"))
        XCTAssertEqual(voice.ownCall?.deafened, true)
        XCTAssertEqual(voice.ownCall?.hand, true)
        XCTAssertEqual(voice.ownCall?.e2ee, "none")
        XCTAssertEqual(voice.occupants(owner, "voice.team@muc2.example")?.map(\.occupantID), ["ann1", "me1"])
        voice.apply(try XCTUnwrap(state("ended")), owner: owner)
        XCTAssertNil(voice.ownCall)
        XCTAssertNil(voice.occupants(owner, "voice.team@muc2.example"), "not watched: the list goes with the call")
    }
}

extension Muc2Tests {
    func testAYesGivenInACallIsForThatCallAlone() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { _ in "" }
        try await api.groupcallAllowClear(account, room: "team@conference.example.org")
        let frame = try XCTUnwrap(transport.last("groupcall", "join"))
        XCTAssertEqual(frame.args["allow_clear"], 1)
        XCTAssertEqual(frame.args["in_call"], 1)
        XCTAssertEqual(frame.args["jid"], "team@conference.example.org")
    }
}

extension Muc2Tests {
    @MainActor
    func testAMoveInAVoiceChannelChangesNothingInTheStore() throws {
        let owner = try BareJID(account)
        let store = Muc2Store(runtime: nil)
        store.apply(.voiceMoved(channel: "voice.team@muc2.example", to: "afk.team@muc2.example"), owner: owner)
        XCTAssertEqual(store.revision, 0, "the voice store's, nothing here changes")
    }
}
