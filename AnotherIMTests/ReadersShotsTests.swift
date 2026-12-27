import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// Our message's menu with who saw it open in it, the actions made way, drawn into PNGs for the eye: the menu with its
/// "N views" line, a room's list with reactions in the readers' lines and one who only reacted, a list long enough
/// for the reactions' tabs, a 1:1 chat's one line; light and dark. Only with READERS_SHOTS_DIR set
/// (TEST_RUNNER_READERS_SHOTS_DIR for xcodebuild); a simulator launched with `MacMeasure` in its defaults draws the
/// Mac's measure in a Mac's window, the menu at the pointer and the bubble not lifted.
@MainActor
final class ReadersShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private let roomJID = "discuss@conference.another.im"
    private let owner = "ann@another.im"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["READERS_SHOTS_DIR"], "no READERS_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["READERS_SHOTS_DIR"] == nil ? XCTestSuite(name: "ReadersShotsTests (off)") : super.defaultTestSuite
    }

    private var platform: String { SharedStyle.isMac ? "mac" : "phone" }
    private let now = Int64(Date().timeIntervalSince1970 * 1_000_000)
    private let minute: Int64 = 60_000_000

    func testTheRoomsList() async throws {
        let (env, room) = try await makeRoom()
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
        try await shoot("\(platform)-menu-light", env: env, room: room, seen: seen, style: .light, opened: false)
        try await shoot("\(platform)-room-light", env: env, room: room, seen: seen, style: .light, opened: true)
        try await shoot("\(platform)-room-dark", env: env, room: room, seen: seen, style: .dark, opened: true)
        try await shoot("\(platform)-foot-light", env: env, room: room, seen: seen, style: .light, opened: false, atFoot: true)
    }

    func testAListLongEnoughForTabs() async throws {
        let (env, room) = try await makeRoom()
        let nicks = ["owl", "asx", "tlasol", "bmt", "rmabnd", "koplenov", "lena", "mira", "oskar", "pavel", "rita", "sam", "tom", "una"]
        let readers = nicks.enumerated().map { reader($0.element, readAt: now - Int64($0.offset + 1) * 7 * minute) }
        let kinds = [
            ChatReactionKind(emoji: "🔥", count: 7, mine: false, reactors: Array(nicks[0 ..< 7])),
            ChatReactionKind(emoji: "👍", count: 4, mine: false, reactors: Array(nicks[5 ..< 9])),
            ChatReactionKind(emoji: "😂", count: 2, mine: false, reactors: ["pavel", "rita"])
        ]
        let seen = ChatSeenBy.merged(ChatReadBy(readers: readers), kinds: kinds, isRoom: true, isOurs: { _ in false }, name: { $0 })
        try await shoot("\(platform)-tabs-light", env: env, room: room, seen: seen, style: .light, opened: true)
    }

    func testTheOneToOneLine() async throws {
        let (env, _) = try await makeRoom()
        let peer = ChatRoomReader(reader: "jid:owl@another.im", name: "Owl", timestamp: 1, realJid: "owl@another.im", readAt: now - 2 * minute)
        let seen = ChatSeenBy.merged(
            ChatReadBy(readers: [peer]),
            kinds: [ChatReactionKind(emoji: "❤️", count: 1, mine: false, reactors: ["owl@another.im"])],
            isRoom: false, isOurs: { _ in false }, name: { _ in "Owl" }
        )
        try await shoot("\(platform)-chat-light", env: env, room: nil, seen: seen, style: .light, opened: true)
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

    private func shoot(
        _ name: String, env: AppEnvironment, room: RoomViewModel?, seen: ChatSeenBy, style: UIUserInterfaceStyle, opened: Bool, atFoot: Bool = false
    ) async throws {
        let message = TackyMessage(.object([
            "timestamp": 1_000_000, "is_outgoing": true, "jid": .string(room == nil ? "owl@another.im" : roomJID),
            "from_jid": .string(owner), "id": "m1", "server_status": "sent", "remote_status": "read",
            "content": ["type": "text", "body": "Встреча переносится на четверг, в шесть, у фонтана"]
        ]))
        let items = ChatScreenLayout.buildItems([message], isGroupChat: room != nil, highlightedTimestamp: nil)
        guard case .message(let container) = try XCTUnwrap(items.last) else { return XCTFail("no message row") }
        let row = ChatMessageRow(
            avatars: env.avatars, owner: try BareJID(owner), chat: try BareJID(room == nil ? "owl@another.im" : roomJID), container: container,
            canRetry: false, canReply: true, canReact: true, canEdit: true, canRetract: true, canForward: true,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {},
            authors: room?.authors ?? RoomAuthorsModel.none, isGroupChat: room != nil,
            seenBy: { seen }, onOpenReader: room == nil ? nil : { _ in }
        )
        let size = SharedStyle.isMac ? CGSize(width: 1000, height: 700) : CGSize(width: 393, height: 852)
        let source = SharedStyle.isMac ? CGRect(x: 560, y: atFoot ? 640 : 120, width: 360, height: 44) : CGRect(x: 60, y: atFoot ? 700 : 200, width: 320, height: 64)
        let overlay = KitLiftOverlay(
            source: source,
            trailing: true,
            pointer: SharedStyle.isMac ? CGPoint(x: 600, y: source.midY) : nil,
            opened: opened ? KitMenuEntry.custom("views", AnyView(EmptyView())).id : nil,
            entries: row.menuEntries,
            onDismiss: {},
            lifted: { row.bubble }
        )
        let root = ZStack(alignment: .topLeading) {
            SharedStyle.Colors.ChatBackground.base.ignoresSafeArea()
            // the chat's own bubble, which the mac's menu leaves where it is
            if SharedStyle.isMac {
                row.bubble
                    .frame(width: source.width, height: source.height)
                    .offset(x: source.minX, y: source.minY)
            }
            overlay
        }
        .environmentObject(env)
        .environmentObject(env.avatars)
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(2))
        defer { window.isHidden = true }
        if atFoot {
            // opened by its line, from where the menu stood
            try verifySpeaks()
            XCTAssertTrue(try XCTUnwrap(host.view.spoken(seen.title)).accessibilityActivate())
            try await Task.sleep(for: .seconds(1))
        }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}
