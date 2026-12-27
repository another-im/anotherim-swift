import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The own menus where the room is short, drawn into PNGs for the eye: a chat row's at the list's foot behind the
/// floating bar; a message's, its reactions apart, wherever the message stands; light, dark and at the largest text. Only with MENU_SHOTS_DIR set (TEST_RUNNER_MENU_SHOTS_DIR for
/// xcodebuild).
@MainActor
final class MenuShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private let account = "me@example.org"

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["MENU_SHOTS_DIR"], "no MENU_SHOTS_DIR")
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["MENU_SHOTS_DIR"] == nil ? XCTestSuite(name: "MenuShotsTests (off)") : super.defaultTestSuite
    }

    func testTheRowMenu() async throws {
        let env = try await environment()
        let shell = Shell(env: env)
        await shell.activate()
        await waitUntil { await MainActor.run { shell.chats.hasLoaded && shell.chats.hasAnyChats } }
        for (suffix, style, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large), ("dark", .dark, .large), ("largest", .light, .accessibility5)] {
            let root = RouterView { _ in shell.screen(.chats) }
                .environmentObject(env)
                .environmentObject(env.avatars)
                .environment(\.dynamicTypeSize, size)
            for name in ["top", "above", "behind", "foot"] {
                let window = try show(AnyView(root), style: style)
                try await Task.sleep(for: .seconds(1.5))
                let rows = Self.anchors(in: window)
                let bar = window.bounds.maxY - window.safeAreaInsets.bottom - 40
                let pick = switch name {
                case "top": rows.first { $0.1.minY > 120 }
                case "above": rows.last { $0.1.maxY <= bar }
                case "behind": rows.first { $0.1.maxY > bar }
                default: rows.last { $0.1.minY < window.bounds.maxY - 20 }
                }
                let (anchor, frame) = try XCTUnwrap(pick)
                anchor.hold.onHold()
                try await Task.sleep(for: .seconds(1))
                print("row-\(name)-\(suffix): row \(frame), windows \(Self.windows.count)")
                try draw("row-\(name)-\(suffix)")
                Self.windows.filter { $0.windowLevel >= window.windowLevel }.forEach { $0.isHidden = true }
            }
        }
    }

    private struct Shot {
        let name: String
        let body: String
        var own = false
        /// from the top, or from the foot when negative
        let y: CGFloat
        /// every line a contact's message may have
        var isFull = false
    }

    /// the reactions over the message and the actions by it, closed and opened, wherever the message stands
    func testTheMessageMenu() async throws {
        let long = String(repeating: "The gate code changed, it is 4512 now, and the lift is out until Thursday. ", count: 16)
        let shots = [
            Shot(name: "top", body: "The gate code changed, it is 4512 now", y: 64),
            Shot(name: "middle", body: "The gate code changed, it is 4512 now", y: 330),
            Shot(name: "foot", body: "On my way", own: true, y: -130),
            Shot(name: "full", body: "The gate code changed, it is 4512 now, and the lift is out until Thursday", y: 330, isFull: true),
            Shot(name: "tall", body: long, y: -100),
            Shot(name: "tall-own", body: String(long.prefix(500)), own: true, y: 200)
        ]
        for shot in shots {
            for opened in [false, true] {
                let name = "message-\(shot.name)" + (opened ? "-open" : "")
                try await message(name + "-light", shot, opened: opened)
                if ["full", "tall"].contains(shot.name) { try await message(name + "-keyboard", shot, opened: opened, keyboard: 302) }
                guard ["middle", "foot"].contains(shot.name) else { continue }
                try await message(name + "-dark", shot, opened: opened, style: .dark)
                try await message(name + "-largest", shot, opened: opened, size: .accessibility5)
                try await message(name + "-keyboard", shot, opened: opened, keyboard: 302)
            }
        }
        for opened in [false, true] {
            let name = opened ? "-open" : ""
            try await message("wide-pointer" + name, shots[1], opened: opened, frame: CGSize(width: 1000, height: 700), pointer: CGPoint(x: 520, y: 340))
            try await message("wide-corner" + name, shots[1], opened: opened, frame: CGSize(width: 1000, height: 700), pointer: CGPoint(x: 960, y: 660))
            try await message("wide-hold" + name, shots[2], opened: opened, frame: CGSize(width: 1000, height: 700))
        }
    }

    /// a submenu with a tick: its lines stand one under another
    func testTheTicks() async throws {
        guard case .item(let notify) = try XCTUnwrap(ChatNotifyMenu.entries(level: .mentions, isRoom: true, end: nil) { _ in }.first) else { return XCTFail("no submenu") }
        for (name, style, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large), ("dark", .dark, .large), ("largest", .light, .accessibility5)] {
            let window = try show(AnyView(KitMenuPanel(entries: notify.children, maxWidth: 380) {}.environment(\.dynamicTypeSize, size)), style: style)
            try await Task.sleep(for: .seconds(1))
            try draw("ticks-\(name)", window: window)
            window.isHidden = true
        }
    }

    /// the padlock's menu: the longest of its lines beside the tick's place and the glyph
    func testThePadlock() async throws {
        let lines: [KitMenuEntry] = [
            .item(KitMenuItem(id: "lock.omemo", title: "Encrypted (OMEMO)", systemImage: "lock", isChecked: true)),
            .item(KitMenuItem(id: "lock.none", title: "Not encrypted", systemImage: "lock.open")),
            .item(KitMenuItem(id: "keys", title: "Encryption", systemImage: "key"))
        ]
        for (name, style, size) in [("light", UIUserInterfaceStyle.light, DynamicTypeSize.large), ("dark", .dark, .large), ("xxxl", .light, .xxxLarge), ("largest", .light, .accessibility5)] {
            let window = try show(AnyView(KitMenuPanel(entries: lines, maxWidth: 380) {}.environment(\.dynamicTypeSize, size)), style: style)
            try await Task.sleep(for: .seconds(1))
            try draw("padlock-\(name)", window: window)
            window.isHidden = true
        }
    }

    // MARK: - Drawing

    private func message(
        _ name: String, _ shot: Shot, opened: Bool, style: UIUserInterfaceStyle = .light,
        size: DynamicTypeSize = .large, keyboard: CGFloat = 0, frame: CGSize? = nil, pointer: CGPoint? = nil
    ) async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let message = TackyMessage([
            "timestamp": 1_000_000, "is_outgoing": .bool(shot.own), "jid": "lena@example.org",
            "from_jid": .string(shot.own ? account : "lena@example.org"), "id": "m1", "server_status": "sent",
            "content": ["type": "text", "body": .string(shot.body)]
        ])
        guard case .message(let container) = try XCTUnwrap(ChatScreenLayout.buildItems([message]).last) else { return XCTFail("no message row") }
        let row = ChatMessageRow(
            avatars: env.avatars, owner: try BareJID(account), chat: try BareJID("lena@example.org"), container: container,
            canRetry: false, canReply: true, canReact: true, canEdit: shot.own || shot.isFull, canRetract: true, canForward: true,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}, canDeleteForMe: true, canReport: shot.isFull
        )
        let bubble = row.bubble.environmentObject(env).environmentObject(env.avatars).environment(\.dynamicTypeSize, size)
        let window = try show(AnyView(EmptyView()), style: style)
        if let frame { window.frame.size = frame }
        let width = window.bounds.width
        let fits = UIHostingController(rootView: bubble).sizeThatFits(in: CGSize(width: min(width - 60, 420), height: .infinity))
        let foot = window.bounds.maxY - keyboard
        let source = CGRect(origin: CGPoint(x: shot.own ? width - 12 - fits.width : 12, y: shot.y < 0 ? foot + shot.y - fits.height : shot.y), size: fits)
        let host = UIHostingController(rootView: ZStack(alignment: .topLeading) {
            SharedStyle.Colors.ChatBackground.base.ignoresSafeArea()
            // the chat's own bubble, which the pointer's menu leaves where it is
            if pointer != nil {
                bubble.frame(width: fits.width, height: fits.height).offset(x: source.minX, y: source.minY).ignoresSafeArea()
            }
            KitLiftOverlay(
                source: source, trailing: shot.own, pointer: pointer, opened: opened ? "bar.reactions" : nil,
                entries: row.menuEntries, onDismiss: {}, lifted: { bubble }
            )
            .environment(\.dynamicTypeSize, size)
            .environment(KitMenuKeys(isOverKeyboard: keyboard > 0))
        })
        host.additionalSafeAreaInsets.bottom = keyboard
        window.rootViewController = host
        try await Task.sleep(for: .seconds(2.5))
        try draw(name, window: window)
        window.isHidden = true
    }

    private func show(_ root: AnyView, style: UIUserInterfaceStyle) throws -> UIWindow {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.overrideUserInterfaceStyle = style
        window.rootViewController = UIHostingController(rootView: root)
        window.makeKeyAndVisible()
        return window
    }

    /// every shown window, the lowest first: a menu stands in one of its own
    private static var windows: [UIWindow] {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
            .filter { !$0.isHidden }.sorted { $0.windowLevel < $1.windowLevel }
    }

    private func draw(_ name: String, window: UIWindow? = nil) throws {
        let windows = window.map { [$0] } ?? Self.windows
        let bounds = try XCTUnwrap(windows.first).bounds
        let image = UIGraphicsImageRenderer(bounds: bounds).image { _ in
            windows.forEach { $0.drawHierarchy(in: bounds, afterScreenUpdates: true) }
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name).png"))
    }

    /// the held views in the window, from the top
    private static func anchors(in window: UIWindow) -> [(KitHoldAnchorView, CGRect)] {
        func all(_ view: UIView) -> [KitHoldAnchorView] {
            view.subviews.flatMap { ($0 as? KitHoldAnchorView).map { [$0] } ?? all($0) }
        }
        return all(window).map { ($0, $0.convert($0.bounds, to: nil)) }.sorted { $0.1.minY < $1.1.minY }
    }

    private func environment() async throws -> AppEnvironment {
        let account = account
        let now = Date().timeIntervalSince1970 * 1_000_000
        let extra = (0 ..< 14).map { index -> JSONValue in
            let jid = JSONValue.string("person\(index)@example.org")
            return ["jid": jid, "name": .string("Person \(index)"), "last_activity": .number(now - Double(index + 1) * 60_000_000)]
        }
        let rows = JSONValue.array(UIShotsTests.chatRows().map(\.raw) + extra)
        let transport = FakeTransport()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "chatlist get": rows
            case "account list": [.string(account)]
            case "account get": ["jid": .string(account), "enabled": true]
            case "blocking list": []
            case "nick get": ""
            default: .null
            }
        }
        let env = AppEnvironment.makeForTesting(transport: transport)
        try await env.xmppRuntime().start()
        return env
    }
}
