import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The group and room pages written on the kit, drawn into PNGs for the eye from a fake room: light, dark and one
/// at the largest text. Only with ROOMS_SHOTS_DIR set (TEST_RUNNER_ROOMS_SHOTS_DIR for xcodebuild).
@MainActor
final class RoomsShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private let roomJID = "discuss@conference.another.im"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["ROOMS_SHOTS_DIR"], "no ROOMS_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["ROOMS_SHOTS_DIR"] == nil ? XCTestSuite(name: "RoomsShotsTests (off)") : super.defaultTestSuite
    }

    func testGroupInfo() async throws {
        let (env, room) = try await makeRoom()
        try await shootAll("group-info", env: env, height: 2300) { NavigationStack { RoomInfoScreen(room: room) } }
    }

    func testMembers() async throws {
        let (env, room) = try await makeRoom()
        try await shootAll("members", env: env) { NavigationStack { RoomMembersScreen(room: room, env: env, onMention: { _ in }) } }
        try await shootAll("banned", env: env, large: false) { NavigationStack { RoomBanListScreen(room: room) } }
        try await shootAll("subscribers", env: env, large: false) { NavigationStack { RoomSubscribersScreen(room: room) } }
    }

    func testMemberCard() async throws {
        let (env, room) = try await makeRoom()
        try await shootAll("member-card", env: env) { NavigationStack { RoomMemberCard(room: room, nick: "tlasol", onMention: { _ in }) } }
        try await shootAll("member-card-self", env: env, large: false) {
            NavigationStack { RoomMemberCard(room: room, nick: Self.ownNick, onMention: { _ in }) }
        }
    }

    func testNewAndJoin() async throws {
        let (env, room) = try await makeRoom()
        try await shootAll("new-group", env: env) { NewGroupSheet(onCreated: { _, _ in }) }
        try await shootAll("join", env: env) { JoinRoomSheet(initialAddress: room.roomJID, onJoined: { _, _ in }) }
        try await shootAll("invite", env: env, large: false) {
            ContactPickerSheet(owner: room.owner, title: "Invite", note: "New members cannot read encrypted messages sent before they joined") { _ in }
        }
    }

    func testSettingsAndCaptcha() async throws {
        let (env, room) = try await makeRoom()
        try await shootAll("settings", env: env, height: 1200) { NavigationStack { RoomEditScreen(room: room) } }
        let challenge = TackyTypes.CaptchaChallengeEvent(fromWire: [
            "acc": "ann@another.im", "from": .string(roomJID), "id": "c1", "known": true,
            "text": "Ответьте, чтобы войти в группу",
            "form": ["fields": [
                ["var": "FORM_TYPE", "type": "hidden", "value": ["urn:xmpp:captcha"]],
                ["var": "ocr", "type": "text-single", "label": "Введите буквы с картинки"],
                ["var": "remember", "type": "boolean", "label": "Не спрашивать на этом устройстве"]
            ]]
        ])
        try await shootAll("captcha", env: env, large: false) { RoomCaptchaSheet(challenge: challenge, onAnswer: { _ in }, onCancel: {}) }
    }

    func testGroupCallKeysAndHats() async throws {
        let (env, room) = try await makeRoom()
        try await shootAll("group-call", env: env) { GroupCallScreen(room: room) }
        try await shootAll("room-keys", env: env, large: false) { NavigationStack { RoomEncryptionScreen(room: room) } }
        try await shootAll("hats", env: env) { RoomHatsSheet(api: try? env.api(), owner: room.owner, room: room.roomJID) }
        try await shootAll("hat-edit", env: env, large: false) {
            RoomHatEditSheet(api: nil, draft: HatDraft(uri: "urn:uuid:1", title: "Садовники", angle: 130, isNew: false), autoAngle: 40) { _, _ in }
        }
    }

    func testRoomWithChannels() async throws {
        let env = try await makeMuc2()
        let store = env.muc2
        store.setRows([
            muxEntry("garden@rooms.example.org", name: "Garden"),
            muxEntry("tools.garden@rooms.example.org", name: "Garden · tools", unread: 3),
            muxEntry("seeds.garden@rooms.example.org", name: "Garden · seeds", unread: 12)
        ], owner: muxOwner)
        _ = store.room(muxOwner, muxRoom)
        _ = store.channels(muxOwner, muxRoom)
        _ = store.permissions(muxOwner, muxRoom)
        _ = store.services(muxOwner)
        _ = store.room(muxOwner, muxStranger)
        try await Task.sleep(for: .seconds(1))
        try await shootAll("muc2-room", env: env, height: 1000) { NavigationStack { Muc2RoomScreen(env: env, owner: muxOwner, room: muxRoom) } }
        try await shootAll("muc2-room-join", env: env, large: false) { NavigationStack { Muc2RoomScreen(env: env, owner: muxOwner, room: muxStranger) } }
        try await shootAll("muc2-invite", env: env, height: 1100) { Muc2InviteForm(store: store, owner: muxOwner, room: muxRoom) }
        try await shootAll("muc2-settings", env: env, height: 1200) { Muc2RoomSettingsSheet(store: store, api: try? env.api(), owner: muxOwner, room: muxRoom) }
        let channel = "seeds.garden@rooms.example.org"
        try await shootAll("muc2-access", env: env) {
            Muc2ChannelAccessSheet(api: try? env.api(), owner: muxOwner, room: muxRoom, channel: channel, channelName: "seeds")
        }
        try await shootAll("muc2-notify", env: env, large: false) {
            Muc2ChannelNotifySheet(api: try? env.api(), owner: muxOwner, room: muxRoom, channel: channel, roomHasDefaults: true)
        }
        try await shootAll("muc2-new-channel", env: env, large: false) { Muc2NewChannelSheet { _, _, _ in "" } }
        try await shootAll("muc2-join-sheet", env: env, large: false) { Muc2JoinSheet(store: store, onJoined: { _, _ in }) }
    }

    func testNetworks() async throws {
        let env = try await makeNetworks()
        let owner = try BareJID(netAccount)
        await GatewayList.shared.load(owner, api: try env.api())
        try await Task.sleep(for: .seconds(1))
        let all = GatewayList.shared.gateways(of: owner)
        try await shootAll("networks", env: env) { NavigationStack { NetworksScreen(account: owner) } }
        if let telegram = all.first(where: { $0.jid == netTelegram }) {
            try await shootAll("gateway", env: env, large: false) { NavigationStack { GatewayScreen(id: telegram.id) } }
        }
        if let phone = all.first(where: { $0.jid == netPhone }) {
            try await shootAll("gateway-link", env: env) { GatewayLinkSheet(entry: phone, api: try? env.api()) }
        }
        let command = TackyAPI.AdhocCommand(node: "settings", name: "Settings", jid: netTelegram)
        try await shootAll("gateway-command", env: env, large: false) { GatewayCommandSheet(command: command, account: owner, api: try? env.api()) }
    }

    // MARK: - Drawing

    /// light and dark, and the largest text in light when `large`
    private func shootAll(_ name: String, env: AppEnvironment, large: Bool = true, height: CGFloat = 852, @ViewBuilder _ screen: @escaping () -> some View) async throws {
        try await shoot("\(name)-light", env: env, style: .light, height: height, screen)
        try await shoot("\(name)-dark", env: env, style: .dark, height: height, screen)
        if large {
            try await shoot("\(name)-ax5", env: env, style: .light, size: .accessibility5, height: height, screen)
        }
    }

    private func shoot(
        _ name: String,
        env: AppEnvironment,
        style: UIUserInterfaceStyle,
        size: DynamicTypeSize? = nil,
        height: CGFloat,
        @ViewBuilder _ screen: @escaping () -> some View
    ) async throws {
        let root = RouterView { _ in
            screen()
                .modifier(ShotTypeSize(size: size))
        }
        .environmentObject(env)
        .environmentObject(env.avatars)
        .modifier(TextScaleBody())
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: height))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(2))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }

    // MARK: - A room with channels

    private func muxEntry(_ jid: String, name: String, unread: Int = 0) -> ChatEntry {
        ChatEntry(.object([
            "jid": .string("\(jid)?join"), "kind": "muc", "groupchat": true, "mux_room": .string(muxRoom), "mux_kind": "text",
            "name": .string(name), "unread": .number(Double(unread)), "room_state": "joined", "autojoin": true
        ]))
    }

    private func makeMuc2() async throws -> AppEnvironment {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(muxOwner.rawValue)]
            case "account get": return ["jid": .string(muxOwner.rawValue), "enabled": true]
            case "mux room": return frame.args["jid"].stringValue == muxRoom ? muxGarden : muxKitchen
            case "mux channels": return muxChannels
            case "mux permissions": return ["allow": ["administrator"], "version": "4"]

            case "mux services":
                return [["jid": "rooms.example.org", "name": "Rooms", "may_create": true, "policy": ["anonymous_users": "guest.example.org", "invite_max_uses": 0]]]

            case "mux invites":
                return [
                    ["id": "a1", "label": "Рассылка огорода", "uses": 2, "uses_left": 3, "expire": 1_797_000_000_000_000, "grant": "member"],
                    ["id": "b2", "uses": 4, "grant": "admin"]
                ]

            case "mux overwrites":
                return ["version": "2", "overwrites": [
                    ["hat": .string(Muc2Hat.everyone), "deny": ["send"]], ["hat": .string(Muc2Hat.moderator), "allow": ["send"]]
                ]]

            case "mux hats": return [["uri": "https://rooms.example.org/hats#gardeners", "title": "Садовники", "hue": 130]]
            case "mux subscriptions": return [["channel": "seeds.garden@rooms.example.org", "level": "mentions", "origin": "explicit"]]

            case "mux default_subscriptions":
                return ["version": "1", "rules": [
                    ["hat": .string(Muc2Hat.everyone), "level": "mentions"],
                    ["hat": "https://rooms.example.org/hats#gardeners", "category": "Грядки", "level": "all"]
                ]]

            case "muxvoice channel":
                return ["name": "porch", "room": .string(muxRoom), "transport": "livekit", "e2ee": "pairwise", "chat": true, "video": true, "screen": true, "stage": false, "max": 0, "participants": 2]

            case "muxvoice watch":
                return [
                    ["occupant_id": "ann1", "nick": "Аня", "self_mute": true, "self_deaf": false, "server_mute": false, "server_deaf": false, "camera": false, "screen": false, "hand": false, "speaker": true, "since": 1],
                    ["occupant_id": "bo1", "nick": "Боря", "self_mute": false, "self_deaf": false, "server_mute": true, "server_deaf": false, "camera": true, "screen": true, "hand": true, "speaker": true, "since": 1]
                ]

            default: return .null
            }
        }
        return env
    }

    // MARK: - Networks

    private func makeNetworks() async throws -> AppEnvironment {
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "account list": return [.string(netAccount)]
            case "account get": return ["jid": .string(netAccount), "enabled": true]
            case "search services": return netServices
            case "gateway registration": return frame.args["jid"].stringValue == netTelegram ? ["registered": true] : netLinkForm
            case "adhoc list": return [["node": "settings", "name": "Settings", "jid": .string(netTelegram)], ["node": "sessions", "name": "Active sessions", "jid": .string(netTelegram)]]
            case "adhoc execute": return netCommandStage
            default: return .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return env
    }

    // MARK: - The group

    nonisolated private static let ownNick = "специальная мирная улитка"

    nonisolated private static let occupants: [JSONValue] = [
        ["nick": .string(ownNick), "role": "moderator", "affiliation": "owner", "jid": "ann@another.im/mac", "show": ""],
        ["nick": "owl", "role": "moderator", "affiliation": "owner", "jid": "owl@another.im/a"],
        ["nick": "asx", "role": "moderator", "affiliation": "admin", "jid": "asx@another.im/b", "show": "away"],
        ["nick": "tlasol", "role": "moderator", "affiliation": "admin", "jid": "tlasol@another.im/c"],
        ["nick": "bmt", "role": "participant", "affiliation": "member", "jid": "bmt@another.im/d"],
        ["nick": "rmabnd", "role": "participant", "affiliation": "member", "jid": "rmabnd@another.im/e", "status": "в отпуске до понедельника"],
        ["nick": "koplenov", "role": "visitor", "affiliation": "none", "jid": "koplenov@another.im/f"]
    ]

    /// A room the fake server describes, loaded.
    private func makeRoom() async throws -> (AppEnvironment, RoomViewModel) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let room = roomJID
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            transport.answer(token, Self.answer(frame.module, frame.method, room: room))
        }
        let model = RoomViewModel(
            appEnv: env,
            owner: try BareJID("ann@another.im"),
            room: try BareJID(roomJID),
            entry: ChatEntry(["jid": .string("\(roomJID)?join"), "kind": "muc", "name": "another.im discussion", "autojoin": true])
        )
        await model.start()
        await model.loadMembers()
        try await Task.sleep(for: .milliseconds(500))
        return (env, model)
    }

    nonisolated private static func answer(_ module: String, _ method: String, room: String) -> JSONValue {
        switch (module, method) {
        case ("muc", "my_nick"): .string(ownNick)
        case ("muc", "my_role"): "moderator"
        case ("muc", "my_affiliation"): "owner"
        case ("muc", "room_info"): ["jid": .string(room), "fetched": true, "members_only": false, "name": "another.im discussion", "description": "О клиенте и сервере", "occupants": 7]
        case ("muc", "get_subject"): "Пятничный созвон в 19:00, повестка в закрепе"
        case ("muc", "get_list"): [["jid": "spam@bad.example", "affiliation": "outcast", "reason": "реклама казино в три часа ночи"]]
        case ("muc", "occupants"): .array(occupants)

        case ("muc", "members"): [
            ["jid": "ann@another.im", "affiliation": "owner"], ["jid": "owl@another.im", "affiliation": "owner"],
            ["jid": "asx@another.im", "affiliation": "admin"], ["jid": "tlasol@another.im", "affiliation": "admin"],
            ["jid": "bmt@another.im", "affiliation": "member"], ["jid": "rmabnd@another.im", "affiliation": "member"]
        ]

        case ("omemo", "room_status"): [
            "jid": .string(room), "eligible": false, "enabled": false, "members": [],
            "member_list": "complete", "profile": "v2", "reasons": ["not_members_only"], "unreachable": []
        ]

        case ("groupcall", "status"): ["active": true, "count": 3, "joined": true, "mode": "mesh", "room": .string(room), "unencrypted": true]

        case ("groupcall", "participants"): [
            ["nick": "owl", "state": "active", "video": true, "jid": "owl@another.im/a"],
            ["nick": "asx", "state": "connecting", "jid": "asx@another.im/b"],
            ["nick": "rmabnd", "state": "", "preparing": true]
        ]

        case ("muc", "hats"): [["uri": "urn:uuid:a", "title": "Садовники", "hue": 130], ["uri": "urn:uuid:b", "title": "Повара"]]
        case ("muc", "assigned_hats"): [["uri": "urn:uuid:a", "title": "Садовники", "jid": "owl@another.im"], ["uri": "urn:uuid:a", "title": "Садовники", "jid": "bmt@another.im"]]
        case ("color", "of"): ["angle": 40]
        case ("mucsub", "subscribed"), ("mucsub", "supported"): true
        case ("mucsub", "subscribers"): [["jid": "owl@another.im", "nick": "owl"], ["jid": "bmt@another.im", "nick": ""]]

        case ("color", "batch"): [
            "специальная мирная улитка": "#2a8a9a", "owl": "#3c9a5a", "asx": "#4f8a1f", "tlasol": "#8a4fd8",
            "bmt": "#a07a1a", "rmabnd": "#c0503a", "koplenov": "#3a6ad0"
        ]

        case ("bookmarks", "get_notification"): "on-mention"

        case ("muc", "get_config"): ["fields": [
            ["var": "FORM_TYPE", "type": "hidden", "value": ["http://jabber.org/protocol/muc#roomconfig"]],
            ["var": "muc#roomconfig_roomname", "type": "text-single", "label": "Name", "value": ["another.im discussion"]],
            ["var": "muc#roomconfig_roomdesc", "type": "text-single", "label": "Description", "value": ["О клиенте и сервере"]],
            ["var": "muc#roomconfig_membersonly", "type": "boolean", "value": ["0"]],
            ["var": "muc#roomconfig_publicroom", "type": "boolean", "value": ["1"]],
            ["var": "muc#roomconfig_persistentroom", "type": "boolean", "value": ["1"]],
            ["var": "muc#roomconfig_passwordprotectedroom", "type": "boolean", "value": ["0"]],
            ["var": "muc#roomconfig_roomsecret", "type": "text-private", "value": [""]],
            ["var": "muc#roomconfig_whois", "type": "list-single", "value": ["moderators"], "options": [
                ["label": "Moderators", "value": "moderators"], ["label": "Anyone", "value": "anyone"]
            ]],
            ["var": "muc#roomconfig_allowinvites", "type": "boolean", "value": ["0"]],
            ["var": "muc#roomconfig_mam", "type": "boolean", "value": ["1"]],
            ["var": "muc#roomconfig_lang", "type": "text-single", "label": "Language", "value": ["ru"]]
        ]]

        case ("account", "list"): ["ann@another.im"]
        case ("account", "get"): ["jid": "ann@another.im", "enabled": true]

        case ("roster", "get"): [
            ["jid": "owl@another.im", "name": "Сова", "subscription": "both"],
            ["jid": "bmt@another.im", "name": "Борис", "subscription": "both"],
            ["jid": "koplenov@another.im", "subscription": "both"]
        ]

        default: ""
        }
    }
}

private let muxOwner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
private let muxRoom = "garden@rooms.example.org"
private let muxStranger = "kitchen@rooms.example.org"

private let muxGarden: JSONValue = [
    "jid": "garden@rooms.example.org", "name": "Огород", "description": "Грядки, семена и кто что поливает на этой неделе",
    "members": 48, "online": 7, "public": false, "join_model": "invite", "member": true, "affiliation": "owner", "is_room": true,
    "features": .array([.string(Muc2Abilities.defaultsFeature)]),
    "hats": [["uri": "https://rooms.example.org/hats#gardeners", "title": "Садовники"]]
]

private let muxKitchen: JSONValue = [
    "jid": "kitchen@rooms.example.org", "name": "Кухня", "description": "Рецепты из того, что даёт огород",
    "members": 212, "online": 19, "public": true, "join_model": "knock", "member": false, "is_room": true
]

private let muxChannels: JSONValue = [
    ["jid": "garden@rooms.example.org", "kind": "text", "name": "lobby", "position": 0],
    ["jid": "tools.garden@rooms.example.org", "kind": "text", "name": "инструменты", "position": 1],
    ["jid": "seeds.garden@rooms.example.org", "kind": "text", "name": "семена", "category": "Грядки", "position": 2],
    ["jid": "porch.garden@rooms.example.org", "kind": "voice", "name": "крыльцо", "category": "Грядки", "position": 3]
]

private let netAccount = "shots@example.org"
private let netTelegram = "telegram.example.org"
private let netPhone = "sip.example.org"
private let netFeatures: [JSONValue] = ["jabber:iq:register", "jabber:iq:gateway", "http://jabber.org/protocol/commands"]

private let netServices: JSONValue = [
    ["jid": .string(netTelegram), "name": "Telegram", "identities": [["category": "gateway", "type": "telegram", "name": "Telegram"]], "features": .array(netFeatures)],
    ["jid": "matrix.example.org", "identities": [["category": "gateway", "type": "matrix", "name": ""]], "features": []],
    ["jid": .string(netPhone), "identities": [["category": "gateway", "type": "sip", "name": "Calls and SMS"]], "features": ["jabber:iq:register"]]
]

private let netLinkForm: JSONValue = [
    "registered": false,
    "instructions": "Enter the phone number of your account, with the country code",
    "form": ["fields": [
        ["var": "FORM_TYPE", "type": "hidden", "value": ["jabber:iq:register"]],
        ["var": "phone", "type": "text-single", "label": "Phone number", "required": true, "value": []],
        ["var": "remember", "type": "boolean", "label": "Keep me signed in", "value": ["1"]]
    ]]
]

private let netCommandStage: JSONValue = [
    "status": "executing", "sessionid": "s1", "actions": ["next", "prev"], "default": "next",
    "notes": [["type": "info", "text": "Chats you archive there stay hidden here"]],
    "form": [
        "instructions": "Which chats the gateway brings over",
        "fields": [
            ["var": "groups", "type": "boolean", "label": "Groups", "value": ["1"]],
            ["var": "channels", "type": "boolean", "label": "Channels", "value": ["0"]],
            ["var": "nick", "type": "text-single", "label": "Name shown there", "value": ["snail"]]
        ]
    ]
]

private struct ShotTypeSize: ViewModifier {
    let size: DynamicTypeSize?

    func body(content: Content) -> some View {
        if let size {
            content.dynamicTypeSize(size)
        } else {
            content
        }
    }
}

// MARK: - A private message

extension RoomsShotsTests {
    /// a private message's header and its info, the occupant's card without Private message
    func testPrivateMessage() async throws {
        let (env, room) = try await makeRoom()
        try await shootAll("private-card", env: env, large: false) {
            NavigationStack { RoomMemberCard(room: room, nick: "tlasol", offersPrivateMessage: false) }
        }
        try await shootAll("private-header", env: env, height: 160) {
            ChatHeaderIdentity(name: "tlasol", line: .privateMessage(room: "discuss"), infoLabel: "Member", action: {}, avatar: {
                PrivateChatAvatar(room: room, nick: "tlasol", avatars: env.avatars)
            })
            .padding()
        }
    }
}
