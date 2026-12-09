import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt group pages drawn from a fake room (`RebuildShotsCase`): seven people, a long Cyrillic nick of ours
/// under the owner's crown, Moderator and Owner on us, a long address.
final class RoomsShotsTests: RebuildShotsCase {
    override var area: String { "rooms" }
    private let roomJID = "discuss@conference.another.im"

    func testGroupInfo() async throws {
        let (env, room) = try await makeRoom()
        try await shootAllAwaiting("group-info", env: env, height: 2700) { NavigationStack { RoomInfoScreen(room: room) } }
    }

    func testSettingsAndCaptcha() async throws {
        let (env, room) = try await makeRoom()
        try await shootAllAwaiting("settings", env: env, height: 1200) { NavigationStack { RoomEditScreen(room: room) } }
        let challenge = TackyTypes.CaptchaChallengeEvent(fromWire: [
            "acc": "ann@another.im", "from": "discuss@conference.another.im", "id": "c1", "known": true,
            "text": "Ответьте, чтобы войти в группу",
            "form": ["fields": [
                ["var": "FORM_TYPE", "type": "hidden", "value": ["urn:xmpp:captcha"]],
                ["var": "ocr", "type": "text-single", "label": "Введите буквы с картинки"],
                ["var": "remember", "type": "boolean", "label": "Не спрашивать на этом устройстве"]
            ]]
        ])
        try shootAll("captcha", env: env) {
            RoomCaptchaSheet(challenge: challenge, onAnswer: { _ in }, onCancel: {})
        }
    }

    func testNewAndJoin() async throws {
        let (env, _) = try await makeRoom()
        try await shootAllAwaiting("new-group", env: env, settle: .seconds(4)) { NewGroupSheet(onCreated: { _, _ in }) }
        try await shootAllAwaiting("join", env: env) { JoinRoomSheet(initialAddress: "discuss@conference.another.im", onJoined: { _, _ in }) }
    }

    func testGroupCall() async throws {
        let (env, room) = try await makeRoom()
        try await shootAllAwaiting("group-call", env: env) { GroupCallScreen(room: room) }
    }

    func testRoomKeys() async throws {
        let (env, room) = try await makeRoom()
        try await shootAllAwaiting("room-keys", env: env, large: false) { NavigationStack { RoomEncryptionScreen(room: room) } }
    }

    func testMembers() async throws {
        let (env, room) = try await makeRoom()
        try shootAll("members", env: env) { NavigationStack { RoomMembersScreen(room: room, env: env, onMention: { _ in }) } }
        try shootAll("banned", env: env, large: false) { NavigationStack { RoomBanListScreen(room: room) } }
    }

    func testMemberCard() async throws {
        let (env, room) = try await makeRoom()
        try shootAll("member-card", env: env) {
            NavigationStack { RoomMemberCard(room: room, nick: "tlasol", onMention: { _ in }) }
        }
        try shootAll("member-card-self", env: env, large: false) {
            NavigationStack { RoomMemberCard(room: room, nick: Self.ownNick, onMention: { _ in }) }
        }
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

    /// Two pictures, two files and a link, a week apart, in the room's chat.
    nonisolated private static func media(room: String) -> [JSONValue] {
        let files: [[String]] = [
            ["image", "крыша.jpg", "image/jpeg"], ["image", "двор.jpg", "image/jpeg"],
            ["file", "повестка-пятница.pdf", "application/pdf"], ["file", "бюджет 2027.xlsx", "application/vnd.ms-excel"]
        ]
        var rows: [JSONValue] = files.enumerated().map { index, file in
            [
                "id": .string("f\(index)"), "jid": .string(room), "chat_jid": .string("\(room)?join"),
                "timestamp": .number(Double(1_796_000_000_000_000 - index * 86_400_000_000)),
                "content": ["type": "media", "attachments": [[
                    "type": .string(file[0]), "name": .string(file[1]), "mime": .string(file[2]),
                    "url": .string("https://files.another.im/\(index)"), "size": 482_133
                ]]]
            ]
        }
        rows.append([
            "id": "l0", "jid": .string(room), "chat_jid": .string("\(room)?join"), "timestamp": 1_795_000_000_000_000,
            "content": ["body": "смотрите https://another.im/blog/rooms"]
        ])
        return rows
    }

    /// A room the fake server describes, loaded.
    private func makeRoom() async throws -> (AppEnvironment, RoomViewModel) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let room = roomJID
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("muc", "my_nick"): transport.answer(token, .string(Self.ownNick))
            case ("muc", "my_role"): transport.answer(token, "moderator")
            case ("muc", "my_affiliation"): transport.answer(token, "owner")
            case ("muc", "room_info"): transport.answer(token, ["jid": .string(room), "fetched": true, "members_only": false, "name": "another.im discussion"])
            case ("muc", "get_subject"): transport.answer(token, "Пятничный созвон в 19:00, повестка в закрепе")
            case ("muc", "get_list"): transport.answer(token, [["jid": "spam@bad.example", "affiliation": "outcast", "reason": "реклама казино в три часа ночи"]])
            case ("muc", "occupants"): transport.answer(token, .array(Self.occupants))

            case ("muc", "members"): transport.answer(token, [
                ["jid": "ann@another.im", "affiliation": "owner"], ["jid": "owl@another.im", "affiliation": "owner"],
                ["jid": "asx@another.im", "affiliation": "admin"], ["jid": "tlasol@another.im", "affiliation": "admin"],
                ["jid": "bmt@another.im", "affiliation": "member"], ["jid": "rmabnd@another.im", "affiliation": "member"]
            ])

            case ("omemo", "room_status"): transport.answer(token, [
                "jid": .string(room), "eligible": false, "enabled": false, "members": [],
                "member_list": "complete", "profile": "v2", "reasons": ["not_members_only"], "unreachable": []
            ])

            case ("groupcall", "status"): transport.answer(token, ["active": true, "count": 3, "joined": true, "mode": "mesh", "room": .string(room)])

            case ("groupcall", "participants"): transport.answer(token, [
                ["nick": "owl", "state": "active", "video": true, "jid": "owl@another.im/a"],
                ["nick": "asx", "state": "connecting", "jid": "asx@another.im/b"],
                ["nick": "rmabnd", "state": "", "preparing": true]
            ])

            case ("mucsub", "subscribed"): transport.answer(token, true)
            case ("mucsub", "supported"): transport.answer(token, true)

            case ("color", "batch"): transport.answer(token, [
                Self.ownNick: "#2a8a9a", "owl": "#3c9a5a", "asx": "#4f8a1f", "tlasol": "#8a4fd8",
                "bmt": "#a07a1a", "rmabnd": "#c0503a", "koplenov": "#3a6ad0"
            ])

            case ("bookmarks", "get_notification"): transport.answer(token, "on-mention")

            case ("muc", "get_config"): transport.answer(token, ["fields": [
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
            ]])

            case ("account", "list"): transport.answer(token, ["ann@another.im"])

            case ("account", "get"): transport.answer(token, ["jid": "ann@another.im", "enabled": true])

            case ("roster", "get"): transport.answer(token, [
                ["jid": "owl@another.im", "name": "Сова", "subscription": "both"],
                ["jid": "bmt@another.im", "name": "Борис", "subscription": "both"],
                ["jid": "koplenov@another.im", "subscription": "both"]
            ])

            case ("message", "media_counts"): transport.answer(token, ["media": 2, "file": 2, "audio": 0, "link": 1])
            case ("message", "media"): transport.answer(token, .array(Self.media(room: room)))
            default: transport.answer(token, "")
            }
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
}
