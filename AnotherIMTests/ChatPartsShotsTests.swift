import SwiftUI
import XCTest
@testable import AnotherIM

/// The chat's parts rebuilt after the screen, for the eye: files and pictures, cards, logged calls, the
/// composer's tray and link preview, the voice note's bar, and the pages over the chat.
extension ChatScreenShotsTests {
    /// a picture drawn here, as the sender's thumbnail would come: a `data:` URI
    nonisolated static func thumb(width: Int, height: Int, hue: CGFloat) -> String {
        let size = CGSize(width: width, height: height)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(hue: hue, saturation: 0.55, brightness: 0.85, alpha: 1).cgColor, UIColor(hue: hue + 0.12, saturation: 0.7, brightness: 0.5, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])
            context.cgContext.drawLinearGradient(gradient!, start: .zero, end: CGPoint(x: size.width, y: size.height), options: []) // swiftlint:disable:this force_unwrapping
            UIColor.white.withAlphaComponent(0.35).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: size.width * 0.55, y: size.height * 0.15, width: size.width * 0.25, height: size.width * 0.25))
        }
        return "data:image/jpeg;base64," + (image.jpegData(compressionQuality: 0.8)?.base64EncodedString() ?? "")
    }

    nonisolated static func picture(_ name: String, width: Int, height: Int, hue: CGFloat, video: Bool = false) -> JSONValue {
        [
            "url": .string("https://upload.example.org/\(name)"), "type": video ? "video" : "image", "mime": video ? "video/mp4" : "image/jpeg",
            "name": .string(name), "size": video ? 8_400_000 : 1_240_000, "thumb": .string(thumb(width: width / 10, height: height / 10, hue: hue)),
            "thumb_width": .number(Double(width)), "thumb_height": .number(Double(height)), "duration": video ? 73000 : 0
        ]
    }

    func fileRows() -> [JSONValue] {
        let pdf: JSONValue = ["url": "https://upload.example.org/tickets.pdf", "type": "file", "mime": "application/pdf", "name": "Tickets Zurich–Milan.pdf", "size": 812_000]
        let media = { (body: String, items: [JSONValue]) -> [String: JSONValue] in
            ["content": ["type": "media", "caption": .string(body), "attachments": .array(items)]]
        }
        return [
            row(0, body: "", extra: media("", [Self.picture("station.jpg", width: 1600, height: 1200, hue: 0.55)])),
            row(1, body: "", extra: media("The platform this morning, almost empty", [Self.picture("platform.jpg", width: 900, height: 1600, hue: 0.08)])),
            row(2, outgoing: true, body: "", extra: media("", [Self.picture("clip.mp4", width: 1280, height: 720, hue: 0.75, video: true)])),
            row(3, outgoing: true, body: "", extra: media("", [pdf])),
            row(4, body: "", extra: media("Two from the window", [
                Self.picture("a.jpg", width: 1200, height: 900, hue: 0.3), Self.picture("b.jpg", width: 1200, height: 900, hue: 0.9),
                Self.picture("c.jpg", width: 1200, height: 900, hue: 0.15)
            ])),
            row(5, outgoing: true, body: "", extra: media("", [Self.picture("panorama.jpg", width: 4000, height: 600, hue: 0.6)]))
        ]
    }

    func testTheFiles() async throws {
        let files = fileRows()
        let (env, model) = try await makeModel(rows: files)
        await waitUntil { await MainActor.run { model.messages.count == files.count } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("files-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 1400)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testTheComposerExtras() async throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 200)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
        }
        let tray = ComposerTray()
        let items = tray.add([
            .data(picture.pngData() ?? Data(), name: "beach.png", declaredMIME: "image/png"),
            .data(Data("report".utf8), name: "Quarterly report.pdf", declaredMIME: "application/pdf"),
            .data(picture.pngData() ?? Data(), name: "dunes.png", declaredMIME: "image/png")
        ])
        tray.note(PendingUpload(id: items[0].id, chat: "", name: "beach.png", fraction: 0.4, error: nil, finished: false))
        tray.note(PendingUpload(id: items[2].id, chat: "", name: "dunes.png", fraction: 0, error: "Upload failed", finished: false))
        let links = ComposerLinkPreviews(setting: .always) { _ in throw CancellationError() }
        links.typed("Look at https://trains.example.org/zurich-milan")
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("composer-extras-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 300)) {
                ChatComposer(
                    isFocused: .constant(false), text: .constant("Look at https://trains.example.org/zurich-milan"), isEnabled: true,
                    canAttach: true, allowsFileAttachments: true, takesKeysOnEntry: false, attachmentLimit: 8, tray: tray,
                    editingMessage: nil, replyingToMessage: nil, replyAuthorName: { _ in "" }, onCancelBanner: {}, onPickerError: { _ in },
                    onEdit: { _, _ in true }, onSend: { _, _, _ in true }
                )
                .environment(\.composerLinkPreviews, links)
                .padding(.horizontal, SharedStyle.Space.x8)
                .padding(.vertical, SharedStyle.Composer.barPadding)
                .background(.bar)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .background(SharedStyle.Colors.ChatBackground.base)
            }
        }
    }

    func cardRows() -> [JSONValue] {
        let call = { (minutes: Int64, outgoing: Bool, state: String, duration: Int, video: Bool) -> JSONValue in
            self.row(minutes, body: "", extra: ["content": [
                "type": "call", "direction": .string(outgoing ? "out" : "in"), "state": .string(state), "duration_ms": .number(Double(duration)), "video": .bool(video)
            ]])
        }
        return [
            row(0, body: "", extra: ["content": [
                "type": "location", "lat": 47.3779, "lon": 8.5403, "accuracy": 12, "name": "Zürich HB", "address": "Bahnhofplatz, 8001 Zürich"
            ]]),
            row(1, outgoing: true, body: "", extra: ["content": ["type": "contact", "jid": "sam@example.org", "name": "Sam Rivera", "tel": ["+41 44 123 45 67"]]]),
            row(2, body: "", extra: ["content": ["type": "invite", "room": "bookclub@rooms.example.org", "reason": "Thursday's reading", "state": "pending"]]),
            call(3, true, "ended", 252_000, false),
            call(4, false, "missed", 0, true),
            row(5, body: "The timetable: https://trains.example.org/zurich-milan", extra: ["link_metadata": [[
                "url": "https://trains.example.org/zurich-milan", "title": "Zurich – Milan, every two hours",
                "description": "EuroCity trains through the Gotthard base tunnel, 3 h 17 min, seats from 29 CHF", "site": "Trains"
            ]]])
        ]
    }

    func testTheCards() async throws {
        let cards = cardRows()
        let (env, model) = try await makeModel(rows: cards)
        await waitUntil { await MainActor.run { model.messages.count == cards.count } }
        for style in [UIUserInterfaceStyle.light, .dark] {
            try await shoot("cards-\(style == .dark ? "dark" : "light")", env: env, style: style, size: CGSize(width: 393, height: 1100)) {
                NavigationStack { ChatScreen(viewModel: model) }
            }
        }
        model.stop()
    }

    func testThePickers() async throws {
        let (env, model) = try await makeModel()
        let library = StickerLibrary.for(account: owner.rawValue, environment: env)
        for style in [UIUserInterfaceStyle.light, .dark] {
            let name = style == .dark ? "dark" : "light"
            try await shoot("reactions-\(name)", env: env, style: style, size: CGSize(width: 393, height: 760)) {
                ChatReactionPicker(preferences: EmojiPreferences.for(environment: env), selectedReactions: ["😂"], onSelect: { _ in })
            }
            try await shoot("stickers-\(name)", env: env, style: style, size: CGSize(width: 393, height: 600)) {
                StickerPicker(library: library, onSend: { _ in })
            }
        }
        model.stop()
    }

    func testThePages() async throws {
        let now = Double(Int64(Date().timeIntervalSince1970) * 1_000_000)
        let hour = 3_600_000_000.0
        let scheduled: JSONValue = [
            [
                "timestamp": .number(now), "scheduled_at": .number(now + 2 * hour), "server_status": "scheduled", "is_outgoing": true,
                "content": ["type": "text", "body": "Don't forget the printouts for the station"]
            ],
            [
                "timestamp": .number(now + 1), "scheduled_at": .number(now + 26 * hour), "server_status": "scheduled", "silent": true,
                "is_outgoing": true, "content": ["type": "text", "body": "Good morning! Train at 9:40, platform 4"]
            ],
            [
                "timestamp": .number(now + 2), "scheduled_at": .number(now + 27 * hour), "server_status": "failed", "error": "The server refused it",
                "is_outgoing": true, "content": ["type": "text", "body": "Coffee first?"]
            ]
        ]
        let roster: JSONValue = [
            ["jid": "sam@example.org", "name": "Sam Rivera"], ["jid": "maya@example.org", "name": "Maya Chen"],
            ["jid": "jonas@example.org", "name": "Jonas Weber"]
        ]
        let (env, model) = try await makeModel(answers: ["schedule list": scheduled, "roster get": roster])
        let readers = ChatReadBy(readers: [
            ChatRoomReader(reader: "jid:ann", name: "Ann Lee", timestamp: 1, realJid: "ann@example.org", readAt: Int64(now - hour)),
            ChatRoomReader(reader: "jid:sam", name: "Sam Rivera", timestamp: 1, realJid: "sam@example.org", readAt: Int64(now - 30 * hour))
        ])
        let targets = [
            ForwardTarget(jid: owner.rawValue, name: "Saved messages", isRoom: false, isSelf: true, section: .chats),
            ForwardTarget(jid: "sam@example.org", name: "Sam Rivera", isRoom: false, isSelf: false, section: .chats),
            ForwardTarget(jid: "bookclub@rooms.example.org", name: "Book Club", isRoom: true, isSelf: false, section: .chats),
            ForwardTarget(jid: "jonas@example.org", name: "Jonas Weber", isRoom: false, isSelf: false, section: .contacts)
        ]
        let owner = owner
        for style in [UIUserInterfaceStyle.light, .dark] {
            let name = style == .dark ? "dark" : "light"
            let size = CGSize(width: 393, height: 700)
            try await shoot("schedule-\(name)", env: env, style: style, size: size) {
                ChatScheduleSheet(mode: .send, horizon: 0) { _, _ in }
            }
            try await shoot("scheduled-\(name)", env: env, style: style, size: size) {
                ChatScheduledPage(schedule: model.schedule, chatName: "Ann")
            }
            try await shoot("readers-\(name)", env: env, style: style, size: CGSize(width: 393, height: 400)) {
                NavigationStack { ChatReadersPage(room: nil, owner: owner, readBy: readers) }
            }
            try await shoot("forward-\(name)", env: env, style: style, size: size) {
                ChatForwardPicker(owner: owner, loadTargets: { targets }, isEncrypted: { $0 == "bookclub@rooms.example.org" ? false : true }, onForward: { _, _ in })
            }
            try await shoot("invite-\(name)", env: env, style: style, size: CGSize(width: 393, height: 500)) {
                ContactPickerSheet(owner: owner, title: "Invite", note: "New members cannot read encrypted messages sent before they joined") { _ in }
            }
            try await shoot("unreadable-\(name)", env: env, style: style, size: CGSize(width: 393, height: 600)) {
                ChatUnreadableRunSheet(crypto: 2)
            }
        }
        model.stop()
    }
}
