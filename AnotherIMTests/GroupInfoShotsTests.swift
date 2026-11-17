import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// Group info, the members page and a member's card drawn into PNGs, for
/// the eye: the info panel's width beside a Mac's chat (`MainScreen.infoWidth`),
/// the modal's for the members, and a phone's. A group like the one the
/// user saw: seven people, a long Cyrillic nick of ours under the owner's
/// crown, Moderator and Owner on us, a long address. Only with
/// GROUP_INFO_SHOTS_DIR set (TEST_RUNNER_GROUP_INFO_SHOTS_DIR for
/// xcodebuild); a simulator launched with `MacMeasure` in its defaults
/// draws the Mac's measure and type.
@MainActor
final class GroupInfoShotsTests: XCTestCase {
    private var dir: URL!
    private let roomJID = "discuss@conference.another.im"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["GROUP_INFO_SHOTS_DIR"], "no GROUP_INFO_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["GROUP_INFO_SHOTS_DIR"] == nil ? XCTestSuite(name: "GroupInfoShotsTests (off)") : super.defaultTestSuite
    }

    func testGroupInfo() async throws {
        let (env, room) = try await makeRoom()
        let width: CGFloat = SharedStyle.isMac ? MainScreen.infoWidth : 393
        try shoot("group-info", env: env, size: CGSize(width: width, height: 1720)) { RoomInfoScreen(room: room) }
    }

    func testMembers() async throws {
        let (env, room) = try await makeRoom()
        let width: CGFloat = SharedStyle.isMac ? SharedModalSize.list.width : 393
        try shoot("members", env: env, size: CGSize(width: width, height: 760)) { RoomMembersScreen(room: room, env: env, onMention: { _ in }) }
        try shoot("members-panel", env: env, size: CGSize(width: SharedStyle.isMac ? MainScreen.infoWidth : 320, height: 760)) {
            RoomMembersScreen(room: room, env: env, onMention: { _ in })
        }
    }

    func testMemberCard() async throws {
        let (env, room) = try await makeRoom()
        let width: CGFloat = SharedStyle.isMac ? SharedModalSize.page.width : 393
        try shoot("member-card-self", env: env, size: CGSize(width: width, height: 640)) {
            NavigationStack { RoomMemberCard(room: room, nick: Self.ownNick, onMention: { _ in }) }
        }
        try shoot("member-card", env: env, size: CGSize(width: width, height: 640)) {
            NavigationStack { RoomMemberCard(room: room, nick: "tlasol", onMention: { _ in }) }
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
            case ("muc", "get_subject"): transport.answer(token, "")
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

            case ("groupcall", "status"): transport.answer(token, ["active": false, "count": 0, "joined": false, "mode": "mesh"])
            case ("mucsub", "subscribed"): transport.answer(token, true)
            case ("mucsub", "supported"): transport.answer(token, true)

            case ("color", "batch"): transport.answer(token, [
                Self.ownNick: "#2a8a9a", "owl": "#3c9a5a", "asx": "#4f8a1f", "tlasol": "#8a4fd8",
                "bmt": "#a07a1a", "rmabnd": "#c0503a", "koplenov": "#3a6ad0"
            ])

            case ("bookmarks", "get_notification"): transport.answer(token, "on-mention")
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

    private func shoot(_ name: String, env: AppEnvironment, size: CGSize, @ViewBuilder _ screen: @escaping () -> some View) throws {
        let root = RouterView { _ in screen() }
            .environmentObject(env)
            .environmentObject(env.avatars)
            .modifier(TextScaleBody())
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = .dark
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = host
        window.makeKeyAndVisible()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}
