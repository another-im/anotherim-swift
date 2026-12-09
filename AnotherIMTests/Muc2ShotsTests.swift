import SwiftUI
import XCTest
@testable import AnotherIM

/// A room with channels' screens drawn from a fake server's answers (UIShots.swift).
@MainActor
final class Muc2ShotsTests: XCTestCase {
    override static var defaultTestSuite: XCTestSuite {
        UIShots.isOn ? super.defaultTestSuite : XCTestSuite(name: "Muc2ShotsTests (off)")
    }

    func testTheRoomPage() async throws {
        let env = try await makeEnv()
        let store = env.muc2
        store.setRows([
            entry("garden@rooms.example.org", name: "Garden"),
            entry("tools.garden@rooms.example.org", name: "Garden · tools", unread: 3),
            entry("seeds.garden@rooms.example.org", name: "Garden · seeds", unread: 12, muted: true)
        ], owner: owner)
        _ = store.room(owner, room)
        _ = store.channels(owner, room)
        _ = store.permissions(owner, room)
        await UIShots.until { store.room(owner, room) != nil && store.channels(owner, room) != nil && store.permissions(owner, room) != nil }
        try await UIShots.shoot("rooms/muc2-room", env: env) {
            NavigationStack { Muc2RoomPage(env: env, owner: owner, room: room) }
        }
        let found = await env.muc2Voice.resolve(owner, "porch.garden@rooms.example.org")
        XCTAssertEqual(found?.chat, true)
        _ = store.room(owner, stranger)
        await UIShots.until { store.room(owner, stranger) != nil }
        try await UIShots.shoot("rooms/muc2-room-join", env: env) {
            NavigationStack { Muc2RoomPage(env: env, owner: owner, room: stranger) }
        }
    }

    func testTheInviteSheet() async throws {
        let env = try await makeEnv()
        _ = env.muc2.channels(owner, room)
        _ = env.muc2.services(owner)
        await UIShots.until { env.muc2.channels(owner, room) != nil && env.muc2.services(owner) != nil }
        let model = Muc2InviteFormModel(store: env.muc2, owner: owner, room: room)
        await model.make()
        try await UIShots.shoot("rooms/muc2-invite", env: env) { Muc2InviteSheet(model: model) }
    }

    func testTheChannelSheets() async throws {
        let env = try await makeEnv()
        let api: @MainActor () -> TackyAPI? = { try? env.api() }
        let channel = "seeds.garden@rooms.example.org"
        try await UIShots.shoot("rooms/muc2-access", env: env) {
            Muc2ChannelAccessSheet(model: Muc2ChannelAccessModel(owner: owner, room: room, channel: channel, api: api), channelName: "seeds")
        }
        try await UIShots.shoot("rooms/muc2-notify", env: env) {
            Muc2ChannelNotifySheet(model: Muc2ChannelNotifyModel(owner: owner, room: room, channel: channel, api: api), channelName: "seeds")
        }
        try await UIShots.shoot("rooms/muc2-new-channel", env: env) {
            Muc2NewChannelSheet { _, _, _ in "" }
        }
    }

    func testTheRoomSettings() async throws {
        let env = try await makeEnv()
        let store = env.muc2
        _ = store.room(owner, room)
        _ = store.channels(owner, room)
        _ = store.permissions(owner, room)
        _ = store.services(owner)
        await UIShots.until {
            store.room(owner, room) != nil && store.channels(owner, room) != nil && store.permissions(owner, room) != nil && store.services(owner) != nil
        }
        try await UIShots.shoot("rooms/muc2-settings", env: env, size: CGSize(width: 393, height: 1200)) {
            Muc2RoomSettingsSheet(model: Muc2RoomSettingsModel(store: store, owner: owner, room: room, api: { try? env.api() }))
        }
    }

    func testTheVoiceCall() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        var ann = Muc2VoiceOccupant(occupantID: "ann1", nick: "Ann")
        ann.screen = true
        ann.camera = true
        var bob = Muc2VoiceOccupant(occupantID: "bo1", nick: "Bo")
        bob.serverMute = true
        var cyd = Muc2VoiceOccupant(occupantID: "cy1", nick: "Cy")
        cyd.hand = true
        var own = Muc2VoiceOccupant(occupantID: "me1", nick: "You")
        own.isSelf = true
        own.selfMute = true
        let call = Muc2VoiceStore.OwnCall(
            owner: owner, channel: "porch.garden@rooms.example.org", phase: "live", occupantID: "me1",
            muted: true, deafened: false, hand: false, camera: false, screen: false, e2ee: "none"
        )
        try await UIShots.shoot("rooms/muc2-voice", env: env) {
            NavigationStack {
                Muc2VoiceCallFace(
                    title: "porch", status: "In the call · 4 people", isEncrypted: false, occupants: [ann, bob, cyd, own], own: call,
                    offersChat: true, offersCamera: true, isStage: true, isSpeakerOn: true, act: { _ in }
                )
            }
        }
    }

    // MARK: - The fake server

    private func entry(_ jid: String, name: String, unread: Int = 0, muted: Bool = false) -> ChatEntry {
        var fields: [String: JSONValue] = [
            "jid": .string("\(jid)?join"), "kind": "muc", "groupchat": true, "mux_room": .string(room), "mux_kind": "text",
            "name": .string(name), "unread": .number(Double(unread)), "room_state": "joined", "autojoin": true
        ]
        if muted {
            fields["muted"] = true
            fields["muted_until"] = "never"
        }
        return ChatEntry(.object(fields))
    }

    private func makeEnv() async throws -> AppEnvironment {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "mux room":
                return frame.args["jid"].stringValue == room ? garden : kitchen

            case "mux channels":
                return channels

            case "mux permissions":
                return ["allow": ["administrator"], "version": "4"]

            case "mux services":
                return [["jid": "rooms.example.org", "name": "Rooms", "may_create": true, "policy": ["anonymous_users": "guest.example.org", "invite_max_uses": 0]]]

            case "mux invites":
                return [
                    ["id": "a1", "label": "Allotment newsletter", "uses": 2, "uses_left": 3, "expire": 1_797_000_000_000_000, "grant": "member"],
                    ["id": "b2", "uses": 4, "grant": "admin"]
                ]

            case "mux invite":
                return ["id": "c3", "uri": "https://rooms.example.org/i/garden?t=Qm9yc2NodA", "expire": 1_797_000_000_000_000]

            case "mux overwrites":
                return ["version": "2", "overwrites": [
                    ["hat": .string(Muc2Hat.everyone), "deny": ["send"]], ["hat": .string(Muc2Hat.moderator), "allow": ["send"]]
                ]]

            case "mux hats":
                return [["uri": "https://rooms.example.org/hats#gardeners", "title": "Gardeners", "hue": 130]]

            case "mux subscriptions":
                return [["channel": "seeds.garden@rooms.example.org", "level": "mentions", "origin": "explicit"]]

            case "mux default_subscriptions":
                return ["version": "1", "rules": [
                    ["hat": .string(Muc2Hat.everyone), "level": "mentions"],
                    ["hat": "https://rooms.example.org/hats#gardeners", "category": "Beds", "level": "all"]
                ]]

            case "muxvoice channel":
                return ["name": "porch", "room": .string(room), "transport": "livekit", "e2ee": "pairwise", "chat": true, "video": true, "screen": true, "stage": false, "max": 0, "participants": 2]

            case "muxvoice watch":
                return [
                    ["occupant_id": "ann1", "nick": "Ann", "self_mute": true, "self_deaf": false, "server_mute": false, "server_deaf": false, "camera": false, "screen": false, "hand": false, "speaker": true, "since": 1],
                    ["occupant_id": "bo1", "nick": "Bo", "self_mute": false, "self_deaf": false, "server_mute": false, "server_deaf": false, "camera": true, "screen": true, "hand": false, "speaker": true, "since": 1]
                ]

            default:
                return .null
            }
        }
        return env
    }
}

private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
private let room = "garden@rooms.example.org"
private let stranger = "kitchen@rooms.example.org"

private let garden: JSONValue = [
    "jid": "garden@rooms.example.org", "name": "Garden", "description": "Beds, seeds and who waters what this week",
    "members": 48, "online": 7, "public": false, "join_model": "invite", "member": true, "affiliation": "owner", "is_room": true,
    "features": .array([.string(Muc2Abilities.defaultsFeature)]),
    "hats": [["uri": "https://rooms.example.org/hats#gardeners", "title": "Gardeners"]]
]

private let kitchen: JSONValue = [
    "jid": "kitchen@rooms.example.org", "name": "Kitchen", "description": "Recipes from what the garden gives",
    "members": 212, "online": 19, "public": true, "join_model": "knock", "member": false, "is_room": true
]

private let channels: JSONValue = [
    ["jid": "garden@rooms.example.org", "kind": "text", "name": "lobby", "position": 0],
    ["jid": "tools.garden@rooms.example.org", "kind": "text", "name": "tools", "position": 1],
    ["jid": "seeds.garden@rooms.example.org", "kind": "text", "name": "seeds", "category": "Beds", "position": 2],
    ["jid": "porch.garden@rooms.example.org", "kind": "voice", "name": "porch", "category": "Beds", "position": 3]
]
