import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// "Read by N people" drawn into PNGs, for the eye: a room's list with reactions in the readers' rows and one who
/// only reacted, a 1:1 chat's one row, the empty page; light and dark, a phone's width and the modal's on a Mac. Only
/// with READERS_SHOTS_DIR set (TEST_RUNNER_READERS_SHOTS_DIR for xcodebuild); a simulator launched with `MacMeasure`
/// in its defaults draws the Mac's measure and type.
@MainActor
final class ReadersShotsTests: XCTestCase {
    private var dir: URL!
    private let roomJID = "discuss@conference.another.im"
    private let owner = "ann@another.im"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["READERS_SHOTS_DIR"], "no READERS_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override class var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["READERS_SHOTS_DIR"] == nil ? XCTestSuite(name: "ReadersShotsTests (off)") : super.defaultTestSuite
    }

    private var prefix: String { SharedStyle.isMac ? "mac" : "phone" }
    private var width: CGFloat { SharedStyle.isMac ? SharedModalSize.list.width : 393 }

    func testTheRoomsList() async throws {
        let (env, room) = try await makeRoom()
        let now = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let minute: Int64 = 60_000_000
        let readers = [
            reader("owl", jid: "owl@another.im", readAt: now - 2 * minute),
            reader("tlasol", jid: "tlasol@another.im", readAt: now - 9 * minute),
            reader("asx", jid: "asx@another.im", readAt: now - 26 * 60 * minute),
            reader("bmt", readAt: now - 3 * 24 * 60 * minute),
            reader("rmabnd", jid: "rmabnd@another.im", readAt: 0)
        ]
        let kinds = [
            ChatReactionKind(emoji: "👍", count: 2, mine: false, reactors: ["tlasol", "koplenov"]),
            ChatReactionKind(emoji: "🔥", count: 2, mine: false, reactors: ["bmt", "tlasol"]),
            ChatReactionKind(emoji: "😂", count: 1, mine: false, reactors: ["owl"])
        ]
        let seen = ChatSeenBy.merged(ChatReadBy(readers: readers), kinds: kinds, isRoom: true, isOurs: { _ in false }, name: { $0 })
        let me = try BareJID(owner)
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("\(prefix)-room-\(style == .dark ? "dark" : "light")", env: env, style: style) {
                ChatReadersPage(room: room, owner: me, seen: seen)
            }
        }
    }

    func testTheOneToOneRowAndTheEmptyPage() async throws {
        let (env, _) = try await makeRoom()
        let me = try BareJID(owner)
        let now = Int64(Date().timeIntervalSince1970 * 1_000_000)
        let peer = ChatRoomReader(reader: "jid:owl@another.im", name: "Owl", timestamp: 1, realJid: "owl@another.im", readAt: now - 120_000_000)
        let seen = ChatSeenBy.merged(
            ChatReadBy(readers: [peer]),
            kinds: [ChatReactionKind(emoji: "❤️", count: 1, mine: false, reactors: ["owl@another.im"])],
            isRoom: false, isOurs: { _ in false }, name: { _ in "Owl" }
        )
        try shoot("\(prefix)-chat-light", env: env, style: .light) {
            ChatReadersPage(room: nil, owner: me, seen: seen)
        }
        try shoot("\(prefix)-empty-light", env: env, style: .light) {
            ChatReadersPage(room: nil, owner: me, seen: .none)
        }
    }

    private func reader(_ nick: String, jid: String = "", readAt: Int64) -> ChatRoomReader {
        ChatRoomReader(reader: "occ:" + nick, name: nick, timestamp: 1, nick: nick, realJid: jid, readAt: readAt)
    }

    // MARK: - The room

    nonisolated private static let occupants: [JSONValue] = [
        ["nick": "ann", "role": "moderator", "affiliation": "owner", "jid": "ann@another.im/mac"],
        ["nick": "owl", "role": "moderator", "affiliation": "owner", "jid": "owl@another.im/a"],
        ["nick": "asx", "role": "moderator", "affiliation": "admin", "jid": "asx@another.im/b"],
        ["nick": "tlasol", "role": "moderator", "affiliation": "admin", "jid": "tlasol@another.im/c"],
        ["nick": "bmt", "role": "participant", "affiliation": "member"],
        ["nick": "rmabnd", "role": "participant", "affiliation": "member", "jid": "rmabnd@another.im/e"],
        ["nick": "koplenov", "role": "visitor", "affiliation": "none"]
    ]

    private func makeRoom() async throws -> (AppEnvironment, RoomViewModel) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let room = roomJID
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("muc", "my_nick"): transport.answer(token, "ann")

            case ("muc", "my_role"): transport.answer(token, "moderator")

            case ("muc", "my_affiliation"): transport.answer(token, "owner")

            case ("muc", "room_info"): transport.answer(token, ["jid": .string(room), "fetched": true, "members_only": false, "name": "another.im discussion"])

            case ("muc", "get_subject"): transport.answer(token, "")

            case ("muc", "occupants"): transport.answer(token, .array(Self.occupants))

            case ("muc", "members"): transport.answer(token, [])

            case ("groupcall", "status"): transport.answer(token, ["active": false, "count": 0, "joined": false, "mode": "mesh"])

            case ("color", "batch"): transport.answer(token, [
                "ann": "#2a8a9a", "owl": "#3c9a5a", "asx": "#4f8a1f", "tlasol": "#8a4fd8",
                "bmt": "#a07a1a", "rmabnd": "#c0503a", "koplenov": "#3a6ad0"
            ])

            default: transport.answer(token, "")
            }
        }
        let model = RoomViewModel(
            appEnv: env,
            owner: try BareJID(owner),
            room: try BareJID(roomJID),
            entry: ChatEntry(["jid": .string("\(roomJID)?join"), "kind": "muc", "name": "another.im discussion", "autojoin": true])
        )
        await model.start()
        await model.loadMembers()
        try await Task.sleep(for: .milliseconds(500))
        return (env, model)
    }

    private func shoot(_ name: String, env: AppEnvironment, style: UIUserInterfaceStyle, @ViewBuilder _ screen: @escaping () -> some View) throws {
        let root = RouterView { _ in screen() }
            .environmentObject(env)
            .environmentObject(env.avatars)
            .modifier(TextScaleBody())
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(origin: .zero, size: CGSize(width: width, height: 520)))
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
