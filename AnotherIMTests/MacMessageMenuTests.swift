import Foundation
import SwiftUI
import XCTest
@testable import AnotherIM

/// The mac's right click menu at the pointer, and the keys that walk its lines.
@MainActor
final class MacMessageMenuTests: XCTestCase {
    private let bounds = CGRect(x: 0, y: 40, width: 800, height: 600)
    private let panel = CGSize(width: 250, height: 300)

    func testTheRightClickMenuOpensDownAndRightOfThePointerAndTheRowStays() {
        let place = KitMenuPlacement.place(pointer: CGPoint(x: 100, y: 120), panel: panel, in: bounds)
        XCTAssertEqual(place, .init(sourceShift: 0, panelOrigin: CGPoint(x: 100, y: 120)))
    }

    func testNearTheCornerTheMenuOpensUpAndLeftOfThePointer() {
        let place = KitMenuPlacement.place(pointer: CGPoint(x: 700, y: 560), panel: panel, in: bounds)
        XCTAssertEqual(place.panelOrigin, CGPoint(x: 450, y: 260))
        XCTAssertEqual(place.sourceShift, 0)
    }

    func testAMenuTallerThanTheRoomOnEitherSideStaysInTheWindow() {
        let tall = CGSize(width: 250, height: 500)
        let place = KitMenuPlacement.place(pointer: CGPoint(x: 10, y: 300), panel: tall, in: bounds)
        XCTAssertEqual(place.panelOrigin, CGPoint(x: 10, y: 40))
    }

    func testTheArrowsWalkTheLinesThatActRoundFromTheEnd() {
        let entries: [KitMenuEntry] = [
            .custom("reactions", AnyView(EmptyView())),
            .separator("head"),
            .item(KitMenuItem(id: "reply", title: "Reply")),
            .note("error", "failed"),
            .item(KitMenuItem(id: "off", title: "Off", isEnabled: false)),
            .item(KitMenuItem(id: "delete", title: "Delete", role: .destructive))
        ]
        let ids = KitMenuPanel.lines(entries).map(\.id)
        XCTAssertEqual(ids, ["reply", "delete"])
        XCTAssertEqual(KitMenuPanel.step(ids, from: nil, down: true), "reply")
        XCTAssertEqual(KitMenuPanel.step(ids, from: nil, down: false), "delete")
        XCTAssertEqual(KitMenuPanel.step(ids, from: "reply", down: true), "delete")
        XCTAssertEqual(KitMenuPanel.step(ids, from: "delete", down: true), "reply")
        XCTAssertEqual(KitMenuPanel.step(ids, from: "reply", down: false), "delete")
        XCTAssertNil(KitMenuPanel.step([], from: nil, down: true))
    }

    /// the same message's menu on the phone and on the mac: the same lines in anotherim-js's order, words, glyphs and
    /// roles, for one file and for several; only where Save puts a file differs, not its line
    func testTheMacMenuIsThePhonesMenu() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let message = TackyMessage(.object([
            "timestamp": 1_000_000, "is_outgoing": true, "jid": "peer@example.org", "content": ["body": "мясо хорошее"]
        ]))
        let items = ChatScreenLayout.buildItems([message], isGroupChat: false, highlightedTimestamp: nil)
        guard case .message(let container) = try XCTUnwrap(items.last) else { return XCTFail("no message row") }
        let photo = attachment("cat.jpg", mime: "image/jpeg")
        let document = attachment("notes.pdf", mime: "application/pdf")

        func menu(_ files: [TackyAttachment], isMac: Bool) throws -> [KitMenuEntry] {
            var row = ChatMessageRow(
                avatars: env.avatars, owner: try BareJID("me@example.org"), chat: try BareJID("peer@example.org"), container: container,
                canRetry: false, canReply: true, canReact: false, canEdit: true, canRetract: true, canForward: true,
                allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
                onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
            )
            row.fileEntries = {
                ChatAttachmentActions.entries(files, state: { .loaded(fileURL: URL(filePath: "/tmp/" + $0.name), previewURL: nil) }, items: {
                    ChatAttachmentActions.items($0, state: $1, open: nil, fetch: {}, save: { _ in }, share: { _ in }, remove: {}, isMac: isMac)
                }, saveAll: { _ in })
            }
            return row.menuEntries
        }

        for files in [[photo], [document], [photo, document]] {
            let phone = try menu(files, isMac: false)
            let mac = try menu(files, isMac: true)
            XCTAssertEqual(lines(phone, glyphs: true), lines(mac, glyphs: true))
            XCTAssertTrue(lines(phone, glyphs: false).contains("reply|Reply|normal"))
            XCTAssertTrue(lines(phone, glyphs: false).contains { $0.hasPrefix("delete|") })
        }
        XCTAssertTrue(try lines(menu([photo], isMac: true), glyphs: true).contains("file.save|Save|normal|arrow.down.to.line"))
        // anotherim-js's order on both: the acts, the file's group, the rare ones with Delete from cache, Delete…
        for isMac in [false, true] {
            XCTAssertEqual(try lines(menu([photo], isMac: isMac), glyphs: false).map { String($0.prefix { $0 != "|" }) }, [
                "reply", "forward", "edit", "copy", "select", "separator.files", "file.save", "file.share",
                "separator.rare", "file.remove", "xml", "separator.delete", "delete"
            ])
        }
        let several = try lines(menu([photo, document], isMac: true), glyphs: true)
        XCTAssertTrue(several.contains("file.saveAll|Save all|normal|arrow.down.to.line"))
        XCTAssertEqual(several.filter { $0.contains("file.") }, ["file.saveAll|Save all|normal|arrow.down.to.line"])
    }

    /// every line, a submenu's under it, as id, words, role and (when asked) glyph
    private func lines(_ entries: [KitMenuEntry], glyphs: Bool) -> [String] {
        entries.flatMap { entry -> [String] in
            switch entry {
            case .item(let item):
                let role = item.role == .destructive ? "destructive" : "normal"
                let line = [item.id, item.title, role] + (glyphs ? [item.systemImage ?? "-"] : [])
                return [line.joined(separator: "|")] + lines(item.children, glyphs: glyphs).map { "  " + $0 }

            default:
                return [entry.id]
            }
        }
    }

    private func attachment(_ name: String, mime: String) -> TackyAttachment {
        TackyAttachment(["url": .string("https://files.example.net/" + name), "mime": .string(mime), "name": .string(name)])
    }
}
