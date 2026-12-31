import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The chat page written on the kit, drawn into PNGs for the eye from a fake chat: words, replies, reactions, a
/// photo, two photos, a voice note, a file; a room; selection; the lifted menu; the pins bar; search; light, dark and
/// one at the largest text. Only with CHAT_SHOTS_DIR set (TEST_RUNNER_CHAT_SHOTS_DIR for xcodebuild).
@MainActor
final class ChatShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("lena@example.org") // swiftlint:disable:this force_try
    private let roomJID = "garden@conference.example.org"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"], "no CHAT_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"] == nil ? XCTestSuite(name: "ChatShotsTests (off)") : super.defaultTestSuite
    }

    func testTheChat() async throws {
        try await shoot("chat-light", style: .light) { _ in }
        try await shoot("chat-dark", style: .dark) { _ in }
        try await shoot("chat-ax5", style: .light, size: .accessibility5) { _ in }
    }

    func testSelectionPinsAndSearch() async throws {
        let rows = Self.rows()
        try await shoot("selection-light", style: .light) { model in
            model.selection.toggle(rows[2])
            model.selection.toggle(rows[5])
        }
        try await shoot("pins-light", style: .light) { model in
            model.pins.setShared([ChatPin(at: 1, id: "s1", messageId: "m2", timestamp: rows[2].timestamp, by: "lena@example.org")])
        }
        try await shoot("pins-dark", style: .dark) { model in
            model.pins.setShared([ChatPin(at: 1, id: "s1", messageId: "m2", timestamp: rows[2].timestamp, by: "lena@example.org")])
        }
        try await shoot("search-light", style: .light) { model in
            model.search.open()
            model.search.query = "keys"
        }
    }

    func testTheLiftedMenu() async throws {
        for (name, style) in [("menu-light", UIUserInterfaceStyle.light), ("menu-dark", .dark)] {
            let overlay = { (env: AppEnvironment) -> AnyView in
                let message = Self.rows()[5]
                let items = ChatScreenLayout.buildItems([message])
                guard let container = items.compactMap({ item -> ChatMessageContainerItem? in
                    if case .message(let container) = item { return container } else { return nil }
                }).first else { return AnyView(EmptyView()) }
                let row = ChatMessageRow(
                    avatars: env.avatars, owner: self.owner, chat: self.peer, container: container,
                    canRetry: false, canReply: true, canReact: true, canEdit: true, canRetract: true, canForward: true,
                    allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
                    onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
                )
                return AnyView(KitLiftOverlay(
                    source: CGRect(x: 150, y: 430, width: 235, height: 64), trailing: true, entries: row.menuEntries, onDismiss: {},
                    lifted: { row.bubble }
                ))
            }
            try await shoot(name, style: style, overlay: overlay) { _ in }
        }
    }

    func testTheRoom() async throws {
        try await shoot("room-light", style: .light, room: true) { _ in }
        try await shoot("room-dark", style: .dark, room: true) { _ in }
    }

    /// hats beside names: none, some, more than fit, four and five, "+N" without room, without a hue, an Arabic one; and over stickers
    func testTheHats() async throws {
        let garden = Self.hat("Gardener", 130), keys = Self.hat("Keeper of the keys", 330), night = Self.hat("Night watch", nil)
        let host = Self.hat("Host", 245), cook = Self.hat("Cook", 40)
        let rows: [(String, [TackyTypes.Hat])] = [
            ("owl", []), ("owl", [garden, keys]), ("asx", [host, cook, garden, night]), ("bmt", [host, cook, garden, night, keys]),
            ("a rather long nick", [garden, keys]), ("a longish nick", [host, cook, garden, night, keys]), ("a nicker", [host, cook, garden, night]),
            ("quite an extraordinarily long nickname", [garden, keys]), ("quite an extraordinarily long nickname that never ends", [garden]),
            ("snail", [night]), ("сова", [Self.hat("حارس الليل", 245)])
        ]
        for (name, size, height) in [("hats-normal", DynamicTypeSize.large, 1000.0), ("hats-ax3", .accessibility3, 1800), ("hats-sticker", .large, 852)] {
            for style in [UIUserInterfaceStyle.light, .dark] {
                let env = AppEnvironment.makeForTesting(transport: FakeTransport())
                let view = ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rows.indices, id: \.self) { self.hatRow(rows[$0].0, rows[$0].1, env, sticker: name == "hats-sticker") }
                    }
                }
                .background(SharedStyle.Colors.ChatBackground.base)
                .dynamicTypeSize(size)
                .environmentObject(env)
                .environmentObject(env.avatars)
                try await draw(AnyView(view), "\(name)-\(style == .dark ? "dark" : "light")", style: style, height: height) {}
            }
        }
    }

    private static func hat(_ title: String, _ hue: Double?) -> TackyTypes.Hat {
        TackyTypes.Hat(hue: hue, title: title, uri: "https://example.org/hats#\(title)")
    }

    private func hatRow(_ nick: String, _ hats: [TackyTypes.Hat], _ env: AppEnvironment, sticker: Bool) -> AnyView {
        let picture: JSONValue = ["url": "https://example.org/sun.png", "type": "image", "mime": "image/png", "thumb": .string(Self.pngURI(.clear, .systemOrange)), "width": 512, "height": 384]
        let message = TackyMessage([
            "timestamp": .number(Self.now), "jid": .string("\(roomJID)?join"), "id": .string(nick), "from_jid": .string("\(roomJID)/\(nick)"),
            "nick": .string(nick), "is_outgoing": false, "server_status": "sent", "sticker": .bool(sticker),
            "content": sticker ? ["type": "media", "caption": "", "attachments": [picture]] : ["type": "text", "body": "Close the gate"]
        ])
        let authors = RoomAuthorsModel(room: roomJID)
        authors.setNames([message.fromJID: nick])
        authors.setHats([nick: hats])
        guard let container = ChatScreenLayout.buildItems([message], isGroupChat: true).compactMap({ item -> ChatMessageContainerItem? in
            if case .message(let container) = item { return container } else { return nil }
        }).first else { return AnyView(EmptyView()) }
        return AnyView(ChatMessageRow(
            avatars: env.avatars, owner: owner, chat: peer, container: container,
            canRetry: false, canReply: false, canReact: false, canEdit: false, canRetract: false, canForward: false,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}, authors: authors, isGroupChat: true
        ))
    }

    /// the whole secret chat once they ended it, and while their device is offline
    func testTheSecretChatTheyLeft() async throws {
        let (chat, me) = ("lena@example.org/Phone", owner.rawValue)
        let entry = ChatEntry(["jid": .string(chat), "peer": "lena@example.org", "name": "Lena", "kind": "secret", "otr_state": "encrypted", "otr_trust": "smp", "subscription": "both"])
        let messages = JSONValue.array([(3, false, "Норма получена?"), (2, true, "Норма съедена"), (1, false, "Молодец")].map { ago, isOurs, body in
            [
                "timestamp": .number(Self.now - Double(ago) * 60_000_000), "jid": .string(chat), "id": .string("m\(ago)"),
                "from_jid": .string(isOurs ? me : chat), "is_outgoing": .bool(isOurs), "server_status": "sent", "content": ["type": "text", "body": .string(body)]
            ]
        })
        for (left, said) in [("ended", "finished"), ("offline", "encrypted")] {
            for (look, style, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large), ("dark", .dark, .large), ("largest", .light, .accessibility5)] {
                let transport = FakeTransport()
                transport.answerRequests { frame in
                    switch "\(frame.module) \(frame.method)" {
                    case "account list": [.string(me)]
                    case "message history": messages
                    case "presence resources": [:]
                    case "otr state": ["state": .string(said), "trust": "smp", "fingerprint": "AAAA", "by": "peer", "fingerprint_changed": false, "smp": "none"]
                    default: .null
                    }
                }
                let env = AppEnvironment.makeForTesting(transport: transport)
                try await env.xmppRuntime().start()
                transport.emit("conn", "State", ["acc": .string(me), "state": "connected"])
                let model = try XCTUnwrap(ChatViewModel(appEnv: env, owner: owner, privateChat: entry))
                let root = RouterView { _ in ChatScreen(viewModel: model).dynamicTypeSize(size) }
                    .environmentObject(env)
                    .environmentObject(env.avatars)
                    .modifier(TextScaleBody())
                try await draw(AnyView(root), "secret-they-\(left)-\(look)", style: style) {}
            }
        }
    }

    // MARK: - Rows

    private static let now = Date().timeIntervalSince1970 * 1_000_000 - 3_600_000_000

    private static func rows() -> [TackyMessage] {
        let photo: JSONValue = [
            "url": "https://example.org/garden.jpg", "type": "image", "name": "garden.jpg", "mime": "image/jpeg",
            "thumb": .string(pngURI(.systemTeal, .systemOrange)), "width": 640, "height": 480, "size": 482_000
        ]
        let second: JSONValue = [
            "url": "https://example.org/bench.jpg", "type": "image", "name": "bench.jpg", "mime": "image/jpeg",
            "thumb": .string(pngURI(.systemIndigo, .systemYellow)), "width": 480, "height": 640, "size": 391_000
        ]
        let voice: JSONValue = ["url": "https://example.org/note.ogg", "mime": "audio/ogg", "name": "note.ogg", "kind": "voice", "duration": 14_000, "size": 48_000]
        let file: JSONValue = ["url": "https://example.org/plan.pdf", "mime": "application/pdf", "name": "Garden plan, spring.pdf", "size": 1_840_000]
        var rows: [[String: JSONValue]] = [
            ["from_jid": "lena@example.org", "content": ["type": "text", "body": "Are you coming to the garden on Saturday?"]],
            ["is_outgoing": true, "content": ["type": "text", "body": "Yes, at ten. I will bring the documents and the keys."]],
            [
                "from_jid": "lena@example.org", "content": ["type": "text", "body": "Great, the gate code changed, it is 4512 now"],
                "reactions": ["👍": ["reactors": ["me@example.org"], "mine": true]]
            ],
            ["from_jid": "lena@example.org", "content": ["type": "media", "caption": "", "attachments": [photo]]],
            ["from_jid": "lena@example.org", "content": ["type": "media", "caption": "The new bench and the path", "attachments": [photo, second]]],
            [
                "is_outgoing": true, "content": ["type": "text", "body": "Looks lovely. Who painted it?"],
                "reply_id": "m4", "reply_to_ts": .number(now + 4 * 60_000_000), "reply_body": "The new bench and the path", "reply_author_jid": "lena@example.org"
            ],
            ["from_jid": "lena@example.org", "content": ["type": "media", "caption": "", "attachments": [voice]]],
            [
                "is_outgoing": true, "content": ["type": "media", "caption": "", "attachments": [file]],
                "reactions": ["❤️": ["reactors": ["lena@example.org"], "mine": false]]
            ],
            ["is_outgoing": true, "content": ["type": "text", "body": "Here is the plan for the beds, see you there"]]
        ]
        for index in rows.indices {
            rows[index]["timestamp"] = .number(now + Double(index) * 60_000_000)
            rows[index]["jid"] = "lena@example.org"
            rows[index]["id"] = .string("m\(index)")
            rows[index]["server_status"] = "sent"
            if rows[index]["is_outgoing"] == nil { rows[index]["is_outgoing"] = false }
            if rows[index]["is_outgoing"] == .bool(true) { rows[index]["from_jid"] = "me@example.org" }
            rows[index]["encryption"] = "omemo"
        }
        return rows.map { TackyMessage(.object($0)) }
    }

    private func roomRows() -> [JSONValue] {
        let lines: [(String, String)] = [
            ("tlasol", "The seedlings arrived, twelve boxes"),
            ("owl", "Where do we put them until Saturday?"),
            ("tlasol", "In the shed, it stays cool there"),
            (Self.ownNick, "I can come on Friday to water them"),
            ("asx", "Thanks! The key is under the blue pot"),
            ("owl", "Do not forget to close the gate")
        ]
        return lines.enumerated().map { index, line in
            let own = line.0 == Self.ownNick
            return [
                "timestamp": .number(Self.now + Double(index) * 60_000_000), "jid": .string("\(roomJID)?join"), "id": .string("r\(index)"),
                "from_jid": .string("\(roomJID)/\(line.0)"), "nick": .string(line.0), "is_outgoing": .bool(own), "server_status": "sent",
                "content": ["type": "text", "body": .string(line.1)]
            ]
        }
    }

    private static let ownNick = "snail"

    private static func pngURI(_ ground: UIColor, _ sun: UIColor) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 48), format: format).pngData { context in
            ground.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
            sun.setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 20, y: 10, width: 24, height: 24))
        }
        return "data:image/png;base64," + data.base64EncodedString()
    }

    // MARK: - Drawing

    private func makeChat(room: Bool, rows: [TackyMessage]?) async throws -> (AppEnvironment, ChatViewModel) {
        let transport = FakeTransport()
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let history: [JSONValue] = rows?.map(\.raw) ?? (room ? roomRows() : Self.rows().map(\.raw))
        let roomJID = roomJID
        let ownNick = Self.ownNick
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("message", "history"): .array(history)

            case ("blocking", "list"), ("chatlist", "get"), ("roster", "get"): .array([])

            case ("muc", "my_nick"): .string(ownNick)

            case ("muc", "my_role"): "participant"

            case ("muc", "my_affiliation"): "member"

            case ("muc", "room_info"): ["jid": .string(roomJID), "fetched": true, "name": "Garden club", "occupants": 4]

            case ("muc", "occupants"): [
                [
                    "nick": "tlasol", "role": "moderator", "affiliation": "owner", "show": "online",
                    "hats": [["uri": "https://example.org/hats#gardener", "title": "Gardener", "hue": 130], ["uri": "https://example.org/hats#keys", "title": "Keeper of the keys", "hue": 330]]
                ],
                ["nick": "owl", "role": "participant", "affiliation": "member", "show": "online", "hats": [["uri": "https://example.org/hats#night", "title": "Night watch"]]],
                ["nick": "asx", "role": "participant", "affiliation": "member", "show": "away"],
                ["nick": .string(ownNick), "role": "participant", "affiliation": "member", "show": "online"]
            ]

            default: .null
            }
        }
        let model: ChatViewModel
        if room {
            model = ChatViewModel(
                appEnv: env, owner: owner, peer: try BareJID(roomJID),
                entry: ChatEntry(["jid": .string("\(roomJID)?join"), "kind": "muc", "name": "Garden club", "autojoin": true, "room_state": "joined"]),
                isRoom: true
            )
        } else {
            model = ChatViewModel(appEnv: env, owner: owner, peer: peer, entry: ChatEntry(["jid": "lena@example.org", "name": "Lena"]))
        }
        return (env, model)
    }

    private func shoot(
        _ name: String,
        style: UIUserInterfaceStyle,
        size: DynamicTypeSize? = nil,
        room: Bool = false,
        rows: [TackyMessage]? = nil,
        overlay: ((AppEnvironment) -> AnyView)? = nil,
        _ prepare: @escaping (ChatViewModel) -> Void
    ) async throws {
        let (env, model) = try await makeChat(room: room, rows: rows)
        let root = RouterView { _ in
            Group {
                if let size {
                    ChatScreen(viewModel: model).dynamicTypeSize(size)
                } else {
                    ChatScreen(viewModel: model)
                }
            }
            .overlay { overlay?(env) }
        }
        .environmentObject(env)
        .environmentObject(env.avatars)
        .modifier(TextScaleBody())
        try await draw(AnyView(root), name, style: style) { prepare(model) }
    }

    private func draw(_ root: AnyView, _ name: String, style: UIUserInterfaceStyle, height: CGFloat = 852, _ prepare: () -> Void) async throws {
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: height))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(1.5))
        prepare()
        try await Task.sleep(for: .seconds(1.5))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }
}

extension ChatShotsTests {
    /// a bubble's foot where it is short of room: reactions beside the time, "edited", the lock and the ticks, at each text size
    func testTheFeet() async throws {
        for (name, size) in [("normal", DynamicTypeSize.large), ("xxxl", .xxxLarge), ("ax1", .accessibility1), ("ax3", .accessibility3), ("ax5", .accessibility5)] {
            for (kind, isRoom) in [("chat", false), ("room", true)] {
                let env = AppEnvironment.makeForTesting(transport: FakeTransport())
                let rows = Self.feet(isRoom: isRoom)
                let step = size > .xxxLarge ? 2 : 4
                for first in stride(from: 0, to: rows.count, by: step) {
                    let view = VStack(spacing: 0) {
                        ForEach(first ..< min(first + step, rows.count), id: \.self) { self.footRow(rows[$0], env, isRoom: isRoom) }
                        Spacer(minLength: 0)
                    }
                    .background(SharedStyle.Colors.ChatBackground.base)
                    .dynamicTypeSize(size)
                    .environmentObject(env)
                    .environmentObject(env.avatars)
                    try await draw(AnyView(view), "feet-\(kind)-\(name)-\(first / step)", style: .light) {}
                }
            }
        }
    }

    private static func feet(isRoom: Bool) -> [TackyMessage] {
        let one: JSONValue = ["❤️": ["reactors": ["a"], "mine": true]]
        let four: JSONValue = ["❤️": ["reactors": ["a", "b"], "mine": true], "👍": ["reactors": ["a"]], "🤣": ["reactors": ["c"]], "😮": ["reactors": ["d"]]]
        let photo: JSONValue = [
            "url": "https://example.org/garden.jpg", "type": "image", "name": "garden.jpg", "mime": "image/jpeg",
            "thumb": .string(pngURI(.systemTeal, .systemOrange)), "width": 640, "height": 480
        ]
        let norm: JSONValue = ["type": "text", "body": "Норма сдана, стул молчит"]
        let edit = JSONValue.number(now + 60_000_000)
        var rows: [[String: JSONValue]] = [
            ["content": ["type": "text", "body": "Да"]],
            ["content": norm, "reactions": one],
            ["content": norm, "reactions": one, "edited": true, "edited_ts": edit],
            ["content": norm, "reactions": four, "edited": true, "edited_ts": edit],
            ["is_outgoing": true, "content": norm, "reactions": one, "edited": true, "edited_ts": edit, "remote_status": "read"],
            ["is_outgoing": true, "content": ["type": "text", "body": "Да"], "reactions": four],
            ["content": norm, "reactions": one, "reply_id": "m4", "reply_to_ts": .number(now), "reply_body": "Лозунг принят", "reply_author_jid": "lena@example.org"]
        ]
        if !isRoom {
            rows.append(["content": ["type": "media", "caption": "Новый стул", "attachments": [photo]], "reactions": one, "edited": true, "edited_ts": edit])
        }
        return rows.enumerated().map { index, fields in
            var row = fields
            let isOurs = row["is_outgoing"] == .bool(true)
            row["timestamp"] = .number(now + Double(index) * 1_000_000)
            row["jid"] = isRoom ? "garden@conference.example.org?join" : "lena@example.org"
            row["id"] = .string("f\(index)")
            row["is_outgoing"] = .bool(isOurs)
            row["nick"] = isRoom ? "owl" : ""
            row["from_jid"] = isRoom ? "garden@conference.example.org/owl" : isOurs ? "me@example.org" : "lena@example.org"
            row["server_status"] = "sent"
            row["encryption"] = "omemo"
            return TackyMessage(.object(row))
        }
    }

    private func footRow(_ message: TackyMessage, _ env: AppEnvironment, isRoom: Bool) -> AnyView {
        guard let container = ChatScreenLayout.buildItems([message], isGroupChat: isRoom).compactMap({ item -> ChatMessageContainerItem? in
            if case .message(let container) = item { return container } else { return nil }
        }).first else { return AnyView(EmptyView()) }
        return AnyView(ChatMessageRow(
            avatars: env.avatars, owner: owner, chat: peer, container: container,
            canRetry: false, canReply: false, canReact: true, canEdit: false, canRetract: false, canForward: false,
            allowsPlaintextFallback: false, replyAuthor: "Lena", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}, isGroupChat: isRoom
        ))
    }
}

extension ChatShotsTests {
    /// the buttons under a bot's messages: one line, many, a long label, old and live replies, an encrypted one pressed; the same in a room
    func testTheButtons() async throws {
        for (name, style) in [("light", UIUserInterfaceStyle.light), ("dark", .dark)] {
            try await shoot("buttons-\(name)", style: style, rows: Self.keyboards()) { _ in }
            try await shoot("buttons-room-\(name)", style: style, room: true, rows: Self.keyboards(room: "\(roomJID)")) { model in
                guard let row = model.messages.first(where: { $0.rowID == "k0" }) else { return }
                _ = model.press(row.actions[0], on: row)
            }
        }
        try await shoot("buttons-ax3", style: .light, size: .accessibility3, rows: Self.keyboards()) { _ in }
    }

    private static func keyboards(room: String = "") -> [TackyMessage] {
        func actions(_ labels: [String]) -> JSONValue {
            .array(labels.enumerated().map { ["id": .string("a\($0.offset)"), "label": .string($0.element)] })
        }
        func responses(_ pairs: [(String, String)]) -> JSONValue {
            .array(pairs.map { ["label": .string($0.0), "value": .string($0.1)] })
        }
        var rows: [[String: JSONValue]] = [
            ["content": ["type": "text", "body": "Норма на сегодня выдана. Принимаете?"], "actions": actions(["Принять", "Отказаться"])],
            ["content": ["type": "text", "body": "Какую?"], "actions": actions(["Детская", "Обычная", "Двойная", "Праздничная", "С собой", "Позже"])],
            [
                "content": ["type": "text", "body": "Распишитесь"],
                "actions": actions(["Я, нижеподписавшийся, норму получил и обязуюсь съесть"]), "encryption": "omemo"
            ],
            ["content": ["type": "text", "body": "Съедена?"], "actions": actions(["Да", "Нет"]), "encryption": "omemo"],
            [
                "is_outgoing": true, "encryption": "omemo", "content": ["type": "text", "body": "Да"],
                "reply_id": "k3", "reply_to_ts": .number(now + 3 * 1_000_000), "reply_body": "Съедена?"
            ],
            ["content": ["type": "text", "body": "Запить?"], "responses": responses([("Чай", "Чай"), ("Вода", "Вода")])],
            ["content": ["type": "text", "body": "Оцените норму"], "responses": responses([("Хорошо", "Хорошо"), ("👍", "Прошу добавки"), ("Без слов", "Без слов")])]
        ]
        for index in rows.indices {
            let isOurs = rows[index]["is_outgoing"] == .bool(true)
            rows[index]["timestamp"] = .number(now + Double(index) * 1_000_000)
            rows[index]["jid"] = room.isEmpty ? "lena@example.org" : .string("\(room)?join")
            rows[index]["nick"] = room.isEmpty ? "" : .string(isOurs ? ownNick : "owl")
            rows[index]["id"] = .string("k\(index)")
            rows[index]["is_outgoing"] = .bool(isOurs)
            rows[index]["from_jid"] = room.isEmpty ? (isOurs ? "me@example.org" : "lena@example.org") : .string("\(room)/\(isOurs ? ownNick : "owl")")
            rows[index]["server_status"] = "sent"
        }
        return rows.map { TackyMessage(.object($0)) }
    }
}
