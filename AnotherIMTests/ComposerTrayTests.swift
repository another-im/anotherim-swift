import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import AnotherIM

/// The tray of files over the composer (ComposerTray.swift, after
/// anotherim-js state/drafts.ts and views/composer.ts): what goes in and
/// out, when Send can send, how the words pair with the files, and that a
/// paste queues instead of sending.
@MainActor
final class ComposerTrayTests: XCTestCase {
    private func picture(_ name: String = "a.png") -> PickedAttachment {
        PickedAttachment(source: .data(Data([1, 2, 3])), name: name, mime: "image/png", size: 3)
    }

    private func document(_ name: String = "notes.pdf") -> PickedAttachment {
        PickedAttachment(source: .data(Data([4, 5])), name: name, mime: "application/pdf", size: 2)
    }

    // MARK: - In and out

    func testFilesQueueInTheOrderPickedAndACrossTakesOneOut() {
        let tray = ComposerTray()
        let first = picture("1.png"), second = document(), third = picture("3.png")
        tray.add([first, second])
        tray.add([third])
        XCTAssertEqual(tray.items.map(\.name), ["1.png", "notes.pdf", "3.png"])
        tray.remove(id: second.id)
        XCTAssertEqual(tray.items.map(\.name), ["1.png", "3.png"])
        tray.remove(id: "not-there")
        XCTAssertEqual(tray.items.count, 2)
        XCTAssertEqual(tray.take().map(\.id), [first.id, third.id])
        XCTAssertTrue(tray.isEmpty, "Send empties it")
    }

    func testTheLimitAndAChatThatTakesPicturesAloneLeaveFilesOut() {
        let tray = ComposerTray()
        tray.add([picture("1.png"), document(), picture("2.png")], allowsFiles: false, limit: 8)
        XCTAssertEqual(tray.items.map(\.name), ["1.png", "2.png"])
        let taken = tray.add([picture("3.png"), picture("4.png")], limit: 3)
        XCTAssertEqual(taken.map(\.name), ["3.png"])
        XCTAssertEqual(tray.items.count, 3)
    }

    func testARemovedTemporaryCopyIsDeleted() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tray-\(UUID().uuidString).png")
        try Data([1, 2, 3]).write(to: url)
        let item = try PickedAttachment.file(url, temporary: true)
        let tray = ComposerTray()
        tray.add([item])
        tray.remove(id: item.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testEachChatKeepsItsOwnTrayForTheSession() throws {
        let trays = ComposerTrays()
        let account = try BareJID("me@example.org")
        trays.tray(account: account, chat: "ann@example.org").add([picture()])
        XCTAssertEqual(trays.tray(account: account, chat: "ann@example.org").items.count, 1, "back in the chat, still there")
        XCTAssertTrue(trays.tray(account: account, chat: "bob@example.org").isEmpty)
    }

    // MARK: - Send

    func testAnEmptyFieldSendsATrayButAnEditNeverTakesIt() {
        XCTAssertFalse(ComposerTray.canSend(words: "  ", trayCount: 0, editing: false))
        XCTAssertTrue(ComposerTray.canSend(words: "", trayCount: 1, editing: false), "the tray alone sends")
        XCTAssertFalse(ComposerTray.canSend(words: "", trayCount: 2, editing: true), "an edit is words alone")
        XCTAssertTrue(ComposerTray.canSend(words: "fixed", trayCount: 2, editing: true))
        XCTAssertTrue(ComposerTray.canSend(words: "hi", trayCount: 0, editing: false))
    }

    func testOneFileTakesTheWordsAsItsCaption() {
        let file = document()
        let out = ComposerTray.outgoing(words: "  the minutes \n", items: [file], replying: false)
        XCTAssertFalse(out.isAlbum)
        XCTAssertEqual(out.files.map(\.id), [file.id])
        XCTAssertEqual(out.files.map(\.caption), ["the minutes"])
        XCTAssertNil(out.caption)
        XCTAssertNil(out.words)
    }

    func testTwoOrMoreGoAsOneAlbumWithOneCaptionUnderIt() {
        let items = [picture("1.png"), document(), picture("2.png")]
        let out = ComposerTray.outgoing(words: "holiday", items: items, replying: false)
        XCTAssertTrue(out.isAlbum, "any files, not pictures alone")
        XCTAssertEqual(out.files.map(\.id), items.map(\.id))
        XCTAssertEqual(out.files.map(\.caption), [nil, nil, nil])
        XCTAssertEqual(out.caption, "holiday")
        XCTAssertNil(ComposerTray.outgoing(words: " ", items: items, replying: false).caption, "no words, no caption")
    }

    func testWithAReplyUpTheWordsGoAsTheReplyAndTheFilesBare() {
        let out = ComposerTray.outgoing(words: "this one", items: [picture()], replying: true)
        XCTAssertEqual(out.words, "this one")
        XCTAssertEqual(out.files.map(\.caption), [nil])
    }

    // MARK: - Paste

    /// A picture pasted with Cmd-V or Ctrl-V lands in the tray, as the
    /// composer wires the field (ChatScreenInputBox.pasteAttachments);
    /// nothing is sent, and the words typed stay for the caption.
    func testAPastedPictureGoesIntoTheTrayNotOut() async throws {
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4))
        let png = renderer.pngData { $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4)) }
        let tray = ComposerTray()
        let view = ComposerTextView()
        view.text = "look"
        view.pasteboard = TrayPasteboard(type: UTType.png.identifier, data: png)
        var sent = 0
        view.onSubmit = { sent += 1 }
        let pasted = expectation(description: "pasted")
        view.onPasteAttachments = { attachments in
            tray.add(attachments, limit: 8)
            pasted.fulfill()
        }
        view.paste(nil)
        await fulfillment(of: [pasted], timeout: 5)
        XCTAssertEqual(tray.items.map(\.name), ["Pasted image.png"])
        XCTAssertEqual(sent, 0, "a paste sends nothing")
        XCTAssertEqual(view.text, "look")
        let out = ComposerTray.outgoing(words: view.text, items: tray.take(), replying: false)
        XCTAssertEqual(out.files.map(\.caption), ["look"], "Send: the words its caption")
    }
}

/// One item of one type, for the paste.
private final class TrayPasteboard: UIPasteboard {
    private let type: String
    private let stored: Data

    init(type: String, data: Data) {
        self.type = type
        stored = data
        super.init()
    }

    override var numberOfItems: Int {
        1
    }

    override var types: [String] {
        [type]
    }

    override func types(forItemSet _: IndexSet?) -> [[String]]? {
        [[type]]
    }

    override func data(forPasteboardType pasteboardType: String, inItemSet _: IndexSet?) -> [Data]? {
        pasteboardType == type ? [stored] : nil
    }
}
