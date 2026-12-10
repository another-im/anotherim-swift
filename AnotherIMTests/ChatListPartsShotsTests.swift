import SwiftfulRouting
import SwiftUI
import XCTest
@testable import AnotherIM

/// The chat list's later rows, for the eye: each notification level's mark, a stranger's address, a contact
/// request, the strangers whose messages were dropped, a room with channels as one row. Only with CHAT_SHOTS_DIR
/// set; the files are named `list-…` so they never take the chat's names.
@MainActor
final class ChatListPartsShotsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: NSTemporaryDirectory())
    private var suffix = ""

    override func setUpWithError() throws {
        let path = try XCTUnwrap(ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"], "no CHAT_SHOTS_DIR")
        suffix = ProcessInfo.processInfo.environment["CHAT_SHOTS_SUFFIX"].map { "-" + $0 } ?? ""
        dir = URL(fileURLWithPath: path)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override static var defaultTestSuite: XCTestSuite {
        ProcessInfo.processInfo.environment["CHAT_SHOTS_DIR"] == nil ? XCTestSuite(name: "ChatListPartsShotsTests (off)") : super.defaultTestSuite
    }

    static func rows() -> [JSONValue] {
        typealias Fixture = ChatListFixture
        let later = Date().addingTimeInterval(3 * 3600).formatted(.iso8601)
        let room: [String: JSONValue] = ["groupchat": true, "room_state": "joined"]
        let mux = room.merging(["mux_room": "hiking@mux.example.org"]) { $1 }
        let mentionsLater = room.merging(["muted": true, "muted_until": .string(later), "notify": "mentions"]) { $1 }
        return [
            Fixture.row("ann@example.org", name: "Ann Lee", minutes: 2, unread: 1, message: Fixture.text("Quiet is on, no sound but a mention"), extra: ["quiet": true]),
            Fixture.row("night@example.net", name: "Night Owl", minutes: 4, message: Fixture.text("hi! saw your talk, can we chat?"), extra: ["name_source": "carried"]),
            Fixture.row("stranger@example.net", name: "Kim", minutes: 6, message: ["content": ["type": "subscription_request", "body": ""], "encryption": ""], extra: ["name_source": "carried"]),
            Fixture.row("book@conference.example.org?join", name: "Book Club", minutes: 8, unread: 4, message: Fixture.text("chapter nine tonight", extra: ["nick": "maya"]), extra: room.merging(["notify": "all"]) { $1 }),
            Fixture.row("dev@conference.example.org?join", name: "Developers", minutes: 12, unread: 9, message: Fixture.text("the build is green", extra: ["nick": "kai"]), extra: mentionsLater),
            Fixture.row("sam@example.org", name: "Sam Rivera", minutes: 20, unread: 2, message: Fixture.text("off for now"), extra: ["muted": true, "muted_until": "never"]),
            Fixture.row("general@mux.example.org?join", name: "Hiking", minutes: 30, unread: 5, message: Fixture.text("Saturday, 8:00 at the station", extra: ["nick": "lena"]), extra: mux),
            Fixture.row("hiking@mux.example.org?join", name: "Hiking", minutes: 45, unread: 2, message: Fixture.text("welcome!", extra: ["nick": "jo"]), extra: mux)
        ]
    }

    func testTheLaterRows() async throws {
        let rows = Self.rows()
        let fed = try await ChatListFixture.model(rows: rows)
        let model = fed.model
        await waitUntil { await MainActor.run { (model.chats.values.first ?? []).count == rows.count } }
        let owner = try BareJID(ChatListFixture.account)
        for name in ["spam1@bad.example", "spam2@bad.example", "spam3@bad.example", "spam4@bad.example"] {
            fed.transport.emit("message", "Blocked", ["acc": .string(owner.rawValue), "from": .string(name), "reason": "stranger"])
        }
        try await Task.sleep(for: .milliseconds(500))
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("list-later-\(style == .dark ? "dark" : "light")", env: fed.env, style: style, size: CGSize(width: 393, height: 1200)) {
                NavigationStack { ChatsListScreen(viewModel: model, onNewChat: {}) }
            }
        }
        let held = (model.chats.values.first ?? []).first { $0.entry.jid.hasPrefix("book@") }?.id
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("list-notify-menu-\(style == .dark ? "dark" : "light")", env: fed.env, style: style, size: CGSize(width: 393, height: 852)) {
                NavigationStack { ChatsListScreen(viewModel: model, onNewChat: {}, initialMenuRowID: held) }
            }
        }
        model.stop()
    }

    /// the title menu's chevron stays by "Chats" while the wider "Synchronizing…" stands under it
    func testTheTitleWhileSynchronizing() async throws {
        let rows = Self.rows()
        let fed = try await ChatListFixture.model(rows: rows)
        let model = fed.model
        await waitUntil { await MainActor.run { (model.chats.values.first ?? []).count == rows.count } }
        fed.transport.emit("message", "CatchupStarted", ["acc": .string(ChatListFixture.account), "jid": ""])
        await waitUntil { await MainActor.run { model.isSynchronizing } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try shoot("list-title-syncing-\(style == .dark ? "dark" : "light")", env: fed.env, style: style, size: CGSize(width: 393, height: 400)) {
                NavigationStack { ChatsListScreen(viewModel: model, onNewChat: {}) }
            }
        }
        model.stop()
    }

    private func shoot(_ name: String, env: AppEnvironment, style: UIUserInterfaceStyle, size: CGSize, @ViewBuilder _ screen: @escaping () -> some View) throws {
        let window = ChatListFixture.host(env, style: style, size: size, screen)
        RunLoop.main.run(until: Date().addingTimeInterval(2))
        defer { window.isHidden = true }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        try XCTUnwrap(image.pngData()).write(to: dir.appendingPathComponent("\(name)\(suffix).png"))
    }
}
