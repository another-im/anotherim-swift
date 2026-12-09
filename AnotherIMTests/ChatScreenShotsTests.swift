import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The rebuilt chat drawn into PNGs for the eye, from a fake server's history: the whole screen, the composer's
/// states, the own menu over a bubble; light and dark. Only with CHAT_SHOTS_DIR set (TEST_RUNNER_CHAT_SHOTS_DIR
/// for xcodebuild); CHAT_SHOTS_SUFFIX names a run (a text size set on the simulator).
@MainActor
final class ChatScreenShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private var suffix = ""
    private let owner = try! BareJID("me@example.org") // swiftlint:disable:this force_try
    private let peer = try! BareJID("ann@example.org") // swiftlint:disable:this force_try
    private let base: Int64 = 1_780_000_000_000_000
    private let minute: Int64 = 60_000_000
    /// the fake server of the chat made last
    private var transport = FakeTransport()

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"], "no CHAT_SHOTS_DIR")
        suffix = ProcessInfo.processInfo.environment["CHAT_SHOTS_SUFFIX"].map { "-" + $0 } ?? ""
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"] == nil ? XCTestSuite(name: "ChatScreenShotsTests (off)") : super.defaultTestSuite
    }

    func testTheScreen() async throws {
        let (env, model) = try await makeModel()
        let count = rows().count
        await waitUntil { await MainActor.run { model.messages.count == count } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("screen-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        for message in model.messages.suffix(5).prefix(2) {
            model.selection.toggle(message)
        }
        try await Task.sleep(for: .milliseconds(300))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("selection-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testThePins() async throws {
        let (env, model) = try await makeModel()
        let count = rows().count
        await waitUntil { await MainActor.run { model.messages.count == count } }
        try await Task.sleep(for: .milliseconds(500))
        let stamp = { (minutes: Int64) in self.base + minutes * self.minute }
        model.pins.set([ChatPin(at: (stamp(9) + minute) / 1_000_000, id: "r9", messageId: "r9", timestamp: stamp(9))])
        model.pins.setShared([ChatPin(at: (stamp(6) + minute / 2) / 1_000_000, id: "r6", messageId: "r6", timestamp: stamp(6), by: "ann@example.org")])
        try await Task.sleep(for: .milliseconds(300))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("pins-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
            try await shoot("pins-list-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 500)) {
                ChatPinnedList(pins: model.pins, window: model.pinnedRows, onGoto: { _ in })
            }
        }
        model.stop()
    }

    func testTheSearch() async throws {
        let (env, model) = try await makeModel()
        let count = rows().count
        await waitUntil { await MainActor.run { model.messages.count == count } }
        model.search.open()
        model.search.query = "train"
        model.search.run()
        await waitUntil { await MainActor.run { model.search.index >= 0 } }
        try await Task.sleep(for: .milliseconds(300))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("search-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    /// the rows whose words hold `query`, newest first, each with where it matched in code points
    private nonisolated static func searchPage(_ rows: [JSONValue], query: String) -> JSONValue {
        let hits = rows.reversed().compactMap { row -> JSONValue? in
            let body = row["content"]["body"].stringValue
            guard let found = body.range(of: query, options: .caseInsensitive) else { return nil }
            let offset = body.unicodeScalars.distance(from: body.unicodeScalars.startIndex, to: found.lowerBound)
            var fields = row.objectValue
            var content = row["content"].objectValue
            content["matches"] = [["offset": .number(Double(offset)), "length": .number(Double(query.unicodeScalars.count))]]
            fields["content"] = .object(content)
            return .object(fields)
        }
        return ["messages": .array(hits), "complete": true, "last": 0]
    }

    func testTheTimer() async throws {
        let day: JSONValue = 86400
        let timed = rows().enumerated().map { index, row -> JSONValue in
            guard index >= 6 else { return row }
            var fields = row.objectValue
            fields["ttl"] = day
            if index == 7 { fields["expires_at"] = .number(Double(Int64(Date().timeIntervalSince1970 + 30000) * 1_000_000)) }
            return .object(fields)
        }
        let (env, model) = try await makeModel(rows: timed, answers: ["ephemeral get_timer": day])
        await waitUntil { await MainActor.run { model.messages.count == timed.count && model.disappearing.seconds > 0 } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("timer-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testTheXML() async throws {
        let (env, _) = try await makeModel()
        let stanza = #"<message xmlns="jabber:client" from="ann@example.org/phone" to="me@example.org" type="chat" id="r6">"#
            + #"<body>Bahnhofstraße 12, second floor</body><active xmlns="http://jabber.org/protocol/chatstates"/>"#
            + #"<origin-id xmlns="urn:xmpp:sid:0" id="5f1c"/></message>"#
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("xml-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 600)) {
                ChatXMLSheet(load: { stanza })
            }
        }
    }

    func testTheRequest() async throws {
        let (env, model) = try await makeModel()
        let count = rows().count
        await waitUntil { await MainActor.run { model.messages.count == count } }
        transport.emit("roster", "Subscribe", [
            "acc": .string(owner.rawValue), "jid": .string(peer.rawValue), "type": "subscribe", "nick": "Ann Lee",
            "status": "Hi, it's Ann from the book club"
        ])
        await waitUntil { await MainActor.run { model.contactRequest.asking != nil } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("request-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testTheComposer() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let quoted = TackyMessage(row(1, body: "Shall we meet at the station at nine, or is that too early for you?"))
        let own = TackyMessage(row(2, outgoing: true, body: "On my way"))
        let forward = ChatPendingForward([quoted], sourceChat: peer.rawValue) { _ in "Ann" }
        let states = [
            ComposerState(),
            ComposerState(replying: quoted, text: "Nine is fine"),
            ComposerState(editing: own),
            ComposerState(forwarding: forward),
            ComposerState(text: "A long line that wraps under the account's picture to the field's edge", sendsAs: true)
        ]
        for style in [UIUserInterfaceStyle.light, .dark] {
            let views = states.map { state in
                composer(env: env, editing: state.editing, replying: state.replying, forwarding: state.forwarding, text: state.text, sendsAs: state.sendsAs)
            }
            try await shoot("composer-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 620)) {
                VStack(spacing: SharedStyle.Space.x16) {
                    ForEach(Array(views.enumerated()), id: \.offset) { _, view in view }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .background(SharedStyle.Colors.ChatBackground.base)
            }
        }
    }

    func testTheMenu() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        var fields = row(3, body: "Shall we meet at the station at nine, or is that too early for you?").objectValue
        fields["reactions"] = ["👍": ["reactors": ["ann@example.org"], "mine": true]]
        let message = TackyMessage(.object(fields))
        let container = ChatMessageContainerItem(
            message: message,
            config: .init(senderDisplayName: "Ann", showsSenderName: false, showsAvatar: true, reservesAvatarSpace: true, isHighlighted: false)
        )
        let context = ChatRowContext(avatars: env.avatars, owner: owner, chat: peer, canReply: { _ in true }, canReact: { _ in true })
        let entries: [KitMenuEntry] = [
            .custom("reactions", AnyView(ChatMenuReactions(mine: ["👍"], onReact: { _ in }, onMore: {}))),
            .separator("reactions"),
            .item(KitMenuItem(id: "reply", title: String(localized: .chatMessageActionsReply), systemImage: "arrowshape.turn.up.left")),
            .item(KitMenuItem(id: "copy", title: String(localized: .chatMessageActionsCopy), systemImage: "document.on.document")),
            .item(KitMenuItem(id: "forward", title: "Forward…", systemImage: "arrowshape.turn.up.right")),
            .item(KitMenuItem(id: "select", title: "Select", systemImage: "checkmark.circle")),
            .separator("delete"),
            .item(KitMenuItem(id: "delete", title: "Delete", systemImage: "trash", role: .destructive))
        ]
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("menu-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 852)) {
                ZStack {
                    SharedStyle.Colors.ChatBackground.base.ignoresSafeArea()
                    ChatMessageMenuOverlay(
                        target: ChatMenuTarget(container: container, frame: CGRect(x: 36, y: 260, width: 280, height: 86)),
                        context: context,
                        entries: entries,
                        onDismiss: {}
                    )
                }
            }
        }
    }

    // MARK: - Parts

    private struct ComposerState {
        var editing: TackyMessage?
        var replying: TackyMessage?
        var forwarding: ChatPendingForward?
        var text = ""
        var sendsAs = false
    }

    private func composer(
        env: AppEnvironment,
        editing: TackyMessage?,
        replying: TackyMessage?,
        forwarding: ChatPendingForward?,
        text: String,
        sendsAs: Bool
    ) -> some View {
        ChatComposer(
            isFocused: .constant(false),
            text: .constant(text),
            isEnabled: true,
            canAttach: true,
            allowsFileAttachments: true,
            takesKeysOnEntry: false,
            attachmentLimit: 8,
            tray: ComposerTray(),
            editingMessage: editing,
            replyingToMessage: replying,
            replyAuthorName: { _ in "Ann" },
            forwarding: forwarding,
            onCancelBanner: {},
            onPickerError: { _ in },
            onEdit: { _, _ in true },
            onSend: { _, _, _ in true },
            extras: ComposerVoiceNotesAndStickers(voiceNotes: ComposerVoiceNotes(isInCall: { false }, send: { _, _ in })),
            accountFace: sendsAs ? AnyView(KitAvatar(avatars: env.avatars, jid: owner, account: owner, size: .extraSmall)) : nil
        )
        .padding(.horizontal, SharedStyle.Space.x8)
        .padding(.vertical, SharedStyle.Composer.barPadding)
        .background(.bar)
    }

    private func row(_ minutes: Int64, outgoing: Bool = false, body: String, extra: [String: JSONValue] = [:]) -> JSONValue {
        var fields: [String: JSONValue] = [
            "timestamp": .number(Double(base + minutes * minute)), "is_outgoing": .bool(outgoing), "jid": "ann@example.org",
            "from_jid": outgoing ? "me@example.org" : "ann@example.org", "id": .string("r\(minutes)"),
            "server_status": outgoing ? "delivered" : "sent", "content": ["type": "text", "body": .string(body)]
        ]
        for (key, value) in extra { fields[key] = value }
        return .object(fields)
    }

    private func rows() -> [JSONValue] {
        [
            row(0, body: "Morning! Did the tickets come through?"),
            row(1, body: "I think the train leaves at 9:40, platform 4"),
            row(2, outgoing: true, body: "Yes, both of them. I'll bring the printouts too, just in case the app acts up again"),
            row(3, outgoing: true, body: "See you there", extra: ["reactions": ["❤️": ["reactors": ["ann@example.org"], "mine": false]]]),
            row(5, body: "Perfect. Here's the address for later:", extra: ["edited": true]),
            row(6, body: "Bahnhofstraße 12, second floor"),
            row(8, outgoing: true, body: "Got it, the map: https://maps.example.org/bhf12", extra: [
                "reply_id": "r6", "reply_to_ts": .number(Double(base + 6 * minute)), "reply_body": "Bahnhofstraße 12, second floor",
                "reply_author_jid": "ann@example.org"
            ]),
            row(9, body: "`ticket-4711` is the booking code, if they ask. More on example.org/trains"),
            row(10, outgoing: true, body: "👍")
        ]
    }

    /// `answers` by "module method" go before the chat's own
    private func makeModel(rows given: [JSONValue]? = nil, answers: [String: JSONValue] = [:]) async throws -> (AppEnvironment, ChatViewModel) {
        let transport = FakeTransport()
        self.transport = transport
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        let all = given ?? rows()
        transport.answerRequests { frame -> JSONValue in
            if let answer = answers["\(frame.module) \(frame.method)"] { return answer }
            return switch (frame.module, frame.method) {
            case ("message", "history"): .array(all)

            case ("blocking", _): .array([])

            case ("message", "search"): Self.searchPage(all, query: "train")

            // a chat encrypted to one trusted device, so the line under the bar says nothing
            case ("omemo", "is_enabled"): true

            case ("omemo", "trust_list"): [["device": 1, "trust": "trusted", "active": true, "fingerprint": "ab"]]

            default: .null
            }
        }
        let model = ChatViewModel(appEnv: env, owner: owner, peer: peer)
        Task { await model.start() }
        return (env, model)
    }

    /// the main actor is let go while the screen settles, so the work it starts (a page asked at the top) lands
    /// before the picture, as it would in the app
    private func shoot(_ name: String, env: AppEnvironment, style: UIUserInterfaceStyle, size: CGSize, @ViewBuilder _ screen: @escaping () -> some View) async throws {
        let root = RouterView { _ in screen() }
            .environmentObject(env)
            .environmentObject(env.avatars)
            .modifier(TextScaleBody())
        let host = UIHostingController(rootView: root)
        host.overrideUserInterfaceStyle = style
        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(2))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name)\(suffix).png"))
    }
}
