import ImageIO
import SwiftUI
import UIKit
import UniformTypeIdentifiers
import XCTest
@testable import AnotherIM

/// The composer's keys and pastes (ChatComposerField): Return sends as
/// anotherim-js's composer does, Ctrl-V pastes as Cmd-V, and a pasted
/// picture or file goes to the chat as the attachment picker's would.
final class ChatComposerTests: XCTestCase {
    func testReturnSendsAndShiftOrOptionReturnBreaksTheLine() {
        XCTAssertEqual(ComposerKeys.action(keyCode: .keyboardReturnOrEnter, modifiers: [], isComposing: false), .send)
        XCTAssertEqual(ComposerKeys.action(keyCode: .keypadEnter, modifiers: .numericPad, isComposing: false), .send)
        XCTAssertEqual(ComposerKeys.action(keyCode: .keyboardReturnOrEnter, modifiers: .alphaShift, isComposing: false), .send)
        XCTAssertNil(ComposerKeys.action(keyCode: .keyboardReturnOrEnter, modifiers: .shift, isComposing: false))
        XCTAssertNil(ComposerKeys.action(keyCode: .keyboardReturnOrEnter, modifiers: .alternate, isComposing: false))
    }

    /// A Mac's text system puts a plain Return's new line in before
    /// pressesBegan hears it: Return and Ctrl-Return send as key commands
    /// that go first; Shift- and Option-Return break the line by their own,
    /// which plain Return's otherwise took.
    @MainActor
    func testReturnSendsAheadOfTheTextSystem() throws {
        let view = ComposerTextView()
        var sent = 0
        view.onSubmit = { sent += 1 }
        let returns = try XCTUnwrap(view.keyCommands).filter { $0.input == "\r" }
        XCTAssertEqual(
            Set(returns.map(\.modifierFlags.rawValue)),
            Set((ComposerKeys.sendModifiers + ComposerKeys.newLineModifiers).map(\.rawValue))
        )
        XCTAssertTrue(returns.allSatisfy(\.wantsPriorityOverSystemBehavior))
        let plain = try XCTUnwrap(returns.first { $0.modifierFlags.isEmpty })
        view.perform(plain.action)
        XCTAssertEqual(sent, 1)
    }

    @MainActor
    func testShiftOrOptionReturnBreaksTheLine() throws {
        let view = ComposerTextView()
        var sent = 0
        view.onSubmit = { sent += 1 }
        view.text = "one"
        let returns = try XCTUnwrap(view.keyCommands).filter { $0.input == "\r" }
        for modifiers in [UIKeyModifierFlags.shift, .alternate] {
            let command = try XCTUnwrap(returns.first { $0.modifierFlags == modifiers })
            view.perform(command.action)
        }
        XCTAssertEqual(view.text, "one\n\n")
        XCTAssertEqual(sent, 0)
    }

    func testAnInputMethodStillComposingKeepsItsReturn() {
        XCTAssertNil(ComposerKeys.action(keyCode: .keyboardReturnOrEnter, modifiers: [], isComposing: true))
    }

    func testControlVPastesAndOtherKeysAreTyped() {
        XCTAssertEqual(ComposerKeys.action(keyCode: .keyboardV, modifiers: .control, isComposing: false), .paste)
        // Cmd-V is the system's own paste, which reaches paste(_:) by itself.
        XCTAssertNil(ComposerKeys.action(keyCode: .keyboardV, modifiers: .command, isComposing: false))
        XCTAssertNil(ComposerKeys.action(keyCode: .keyboardV, modifiers: [], isComposing: false))
        XCTAssertNil(ComposerKeys.action(keyCode: .keyboardA, modifiers: [], isComposing: false))
    }

    func testPicturesAreAttachedInTheirTypeOrReencoded() {
        XCTAssertEqual(ComposerPaste.choice(for: [UTType.png.identifier]), .image(type: UTType.png.identifier, mime: "image/png"))
        XCTAssertEqual(ComposerPaste.choice(for: [UTType.jpeg.identifier]), .image(type: UTType.jpeg.identifier, mime: "image/jpeg"))
        // A screenshot copied on the Mac: TIFF beside PNG goes as the PNG; TIFF alone becomes PNG.
        XCTAssertEqual(
            ComposerPaste.choice(for: [UTType.tiff.identifier, UTType.png.identifier]),
            .image(type: UTType.png.identifier, mime: "image/png")
        )
        XCTAssertEqual(ComposerPaste.choice(for: [UTType.tiff.identifier]), .image(type: UTType.tiff.identifier, mime: "image/png"))
        XCTAssertEqual(ComposerPaste.choice(for: [UTType.heic.identifier]), .image(type: UTType.heic.identifier, mime: "image/jpeg"))
    }

    func testAFileBeatsItsNameAndWordsStayWords() {
        XCTAssertEqual(ComposerPaste.choice(for: [UTType.utf8PlainText.identifier, UTType.fileURL.identifier]), .file)
        XCTAssertEqual(ComposerPaste.choice(for: [UTType.utf8PlainText.identifier]), .text)
        XCTAssertEqual(ComposerPaste.choice(for: [UTType.html.identifier, UTType.rtf.identifier]), .text)
        XCTAssertEqual(ComposerPaste.choice(for: []), .text)
    }

    /// A Finder file and a copied picture: only the URL and the one
    /// picture type are read, never the pasteboard's `items`, which on the
    /// Mac has the copying app make every type it offers (Cmd-V hung the
    /// computer, 2026-11-11).
    func testAPasteReadsOneRepresentationPerItem() throws {
        let png = try XCTUnwrap(Self.picture(UTType.png))
        let pasteboard = RecordingPasteboard(items: [
            [UTType.utf8PlainText.identifier: Data("a caption".utf8)],
            [UTType.tiff.identifier: Data(count: 8), UTType.png.identifier: png, UTType.pdf.identifier: Data(count: 8)]
        ])

        XCTAssertTrue(ComposerPaste.hasAttachments(pasteboard))
        XCTAssertEqual(pasteboard.reads, [])
        let pasted = ComposerPaste.pasted(from: pasteboard)

        XCTAssertFalse(pasteboard.readAllItems)
        XCTAssertEqual(pasteboard.reads, [UTType.png.identifier])
        XCTAssertEqual(pasted, [.image(png, type: UTType.png.identifier, mime: "image/png", index: 1)])
        let attachments = ComposerPaste.attachments(from: pasted)
        XCTAssertEqual(attachments.map(\.name), ["Pasted image 2.png"])
        XCTAssertEqual(attachments.last?.source, .data(png))
    }

    /// finder copies a file as two items: the file, and its icon as a tiff (2026-11-19, cmd-v gave two files)
    func testAFileFromFinderGoesWithoutItsIcon() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("composer-paste-\(UUID().uuidString).txt")
        try Data("words".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let pasteboard = RecordingPasteboard(items: [
            [UTType.fileURL.identifier: file.dataRepresentation],
            [UTType.tiff.identifier: Data(count: 8)]
        ])

        let pasted = ComposerPaste.pasted(from: pasteboard)

        XCTAssertEqual(pasteboard.reads, [UTType.fileURL.identifier])
        XCTAssertEqual(pasted, [.file(file)])
        XCTAssertEqual(ComposerPaste.attachments(from: pasted).map(\.name), [file.lastPathComponent])
    }

    func testWordsAloneAreNotReadAsAttachments() {
        let pasteboard = RecordingPasteboard(items: [[UTType.utf8PlainText.identifier: Data("hello".utf8), UTType.html.identifier: Data("<b>hello</b>".utf8)]])
        XCTAssertFalse(ComposerPaste.hasAttachments(pasteboard))
        XCTAssertEqual(ComposerPaste.pasted(from: pasteboard), [])
        XCTAssertEqual(pasteboard.reads, [])
    }

    /// A Mac screenshot (TIFF) goes as PNG, an iPhone photo (HEIC) as
    /// JPEG, a large one too, converted by ImageIO with its size kept.
    func testPicturesAreConvertedWithTheirSize() throws {
        let tiff = try XCTUnwrap(Self.picture(UTType.tiff))
        let png = try XCTUnwrap(ComposerPaste.imageData(tiff, from: UTType.tiff.identifier, as: "image/png"))
        XCTAssertEqual(Self.typeAndSize(png)?.type, UTType.png.identifier)

        let large = try XCTUnwrap(Self.picture(UTType.heic, width: 6000, height: 4000))
        let jpeg = try XCTUnwrap(ComposerPaste.imageData(large, from: UTType.heic.identifier, as: "image/jpeg"))
        let converted = try XCTUnwrap(Self.typeAndSize(jpeg))
        XCTAssertEqual(converted.type, UTType.jpeg.identifier)
        XCTAssertEqual(converted.size, CGSize(width: 6000, height: 4000))

        XCTAssertNil(ComposerPaste.imageData(Data(count: 16), from: UTType.tiff.identifier, as: "image/png"))
    }

    /// The text view's paste of words alone is the text view's own; of a
    /// picture, it goes to the chat and the words stay as they were.
    @MainActor
    func testThePastedPictureGoesToTheChat() async throws {
        let png = try XCTUnwrap(Self.picture(UTType.png))
        let view = ComposerTextView()
        view.pasteboard = RecordingPasteboard(items: [[UTType.png.identifier: png]])
        let pasted = expectation(description: "pasted")
        view.onPasteAttachments = { attachments in
            XCTAssertEqual(attachments.map(\.name), ["Pasted image.png"])
            pasted.fulfill()
        }
        XCTAssertTrue(view.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        view.paste(nil)
        await fulfillment(of: [pasted], timeout: 5)
        XCTAssertEqual(view.text, "")
    }

    /// A click on the Mac makes the view first responder, and a pass of
    /// the screen runs before textViewDidBeginEditing tells the binding:
    /// the field keeps the keys (it used to ask them back in that pass,
    /// and every click beeped and lost them).
    @MainActor
    func testAClickKeepsTheKeysThoughAPassRunsBeforeTheBindingHears() throws {
        let model = ComposerFocusModel()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let host = UIHostingController(rootView: ComposerFocusHost(model: model))
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let view = try XCTUnwrap(Self.descendants(of: window).compactMap { $0 as? ComposerTextView }.first)
        let delegate = try XCTUnwrap(view.delegate)
        XCTAssertFalse(view.isFirstResponder)

        // The click: first responder, then a pass, then the delegate.
        view.delegate = nil
        XCTAssertTrue(view.becomeFirstResponder())
        model.text = "a"
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        XCTAssertEqual(view.text, "a", "the pass ran")
        view.delegate = delegate
        delegate.textViewDidBeginEditing?(view)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(view.isFirstResponder, "the click keeps the keys")
        XCTAssertTrue(model.isFocused)

        // The screen still moves the keys when it changes the binding: up
        // to 3 s each, as a loaded simulator can take more than one pass
        // to draw the change and run the hop it schedules.
        model.isFocused = false
        XCTAssertTrue(Self.runLoop(until: { !view.isFirstResponder }), "the screen took the keys")
        model.isFocused = true
        XCTAssertTrue(Self.runLoop(until: { view.isFirstResponder }), "the screen gave them back")
    }

    /// A chat that takes the keys as it opens but learns only after its first pass that it may send: the
    /// composer takes them then.
    @MainActor
    func testAComposerEnabledAfterItOpensTakesTheKeys() {
        let model = ComposerFocusModel()
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: LateComposerHost(model: model))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertFalse(model.isFocused, "not while it may not send")

        model.isEnabled = true
        XCTAssertTrue(Self.runLoop(until: { model.isFocused }), "the keys once it may send")
    }

    func testAKeyAfterTheBindingMovedOnKeepsOnlyWhatWasTyped() {
        XCTAssertEqual(ChatComposerField.words(typed: "Norma 1 soupN", agreed: "Norma 1 soup", bound: ""), "N", "a send emptied it")
        XCTAssertEqual(ChatComposerField.words(typed: "Norma 1 soupN", agreed: "Norma 1 soup", bound: "Norma 1 soup"), "Norma 1 soupN")
        XCTAssertEqual(ChatComposerField.words(typed: "hi @b", agreed: "hi @bob", bound: "hi "), "hi ", "a mention taken whole stays taken")
        XCTAssertEqual(ChatComposerField.words(typed: "", agreed: "", bound: ""), "")
    }

    func testAKeyAnywhereButTheEndAfterASendKeepsOnlyWhatWasTyped() {
        XCTAssertEqual(ChatComposerField.words(typed: "NoXrma soup", agreed: "Norma soup", bound: ""), "X", "typed in the middle")
        XCTAssertEqual(ChatComposerField.words(typed: "XNorma soup", agreed: "Norma soup", bound: ""), "X", "typed at the start")
        XCTAssertEqual(ChatComposerField.words(typed: "soup soup", agreed: "soup", bound: ""), " soup", "a repeat")
        XCTAssertEqual(ChatComposerField.words(typed: "Norm soup", agreed: "Norma soup", bound: ""), "", "a deletion keeps nothing")
        XCTAssertEqual(ChatComposerField.words(typed: "No soup", agreed: "Norma soup", bound: ""), "", "a selection deleted")
        XCTAssertEqual(ChatComposerField.words(typed: "NoXYZ soup", agreed: "Norma soup", bound: ""), "XYZ", "a selection replaced")
        XCTAssertEqual(ChatComposerField.words(typed: "NoXrma soup", agreed: "Norma soup", bound: "kasha"), "kasha", "a binding not emptied wins")
    }

    /// a send empties the draft, and the next key comes before the screen's pass tells the view: the sent words
    /// stay out of the field, the key stays in
    @MainActor
    func testTheNextKeyAfterASendBringsNoSentWordsBack() throws {
        let model = ComposerDraftModel()
        let (window, view) = try Self.hostDraft(model, text: "Norma 1 the kettle confesses")
        defer { window.isHidden = true }

        model.text = ""
        view.text += "N"
        view.delegate?.textViewDidChange?(view)
        XCTAssertEqual(model.text, "N")
        XCTAssertEqual(view.text, "N")
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertEqual(view.text, "N")
    }

    /// keys taken while a send is under way, which the binding refuses, go into the next draft once it is sent
    @MainActor
    func testKeysTheBindingRefusedDuringASendGoIntoTheNextDraft() throws {
        let model = ComposerDraftModel()
        let (window, view) = try Self.hostDraft(model, text: "Norma 2 soup")
        defer { window.isHidden = true }

        model.refuses = true
        view.text += "N"
        view.delegate?.textViewDidChange?(view)
        XCTAssertEqual(model.text, "Norma 2 soup")
        model.refuses = false
        model.text = ""
        view.text += "o"
        view.delegate?.textViewDidChange?(view)
        XCTAssertEqual(model.text, "No")
        XCTAssertEqual(view.text, "No")
    }

    @MainActor
    private static func hostDraft(_ model: ComposerDraftModel, text: String) throws -> (UIWindow, ComposerTextView) {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: ComposerDraftHost(model: model))
        window.makeKeyAndVisible()
        model.text = text
        let field = { descendants(of: window).compactMap { $0 as? ComposerTextView }.first }
        XCTAssertTrue(runLoop(until: { field()?.text == text }))
        let view = try XCTUnwrap(field())
        return (window, view)
    }

    /// The main run loop turned until `done` holds or `timeout` passes.
    private static func runLoop(until done: () -> Bool, timeout: TimeInterval = 3) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !done(), Date() < end {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return done()
    }

    private static func descendants(of view: UIView) -> [UIView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    private static func picture(_ type: UTType, width: Int = 4, height: Int = 3) -> Data? {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        let output = NSMutableData()
        guard let cgImage = image.cgImage,
              let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, cgImage, nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    private static func typeAndSize(_ data: Data) -> (type: String, size: CGSize)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        return (type, CGSize(width: width, height: height))
    }
}

/// The composer's draft and focus, as the chat screen holds them.
@MainActor
private final class ComposerFocusModel: ObservableObject {
    @Published var text = ""
    @Published var isFocused = false
    @Published var isEnabled = false
}

/// The composer of a chat that takes the keys as it opens, enabled when the model says so.
private struct LateComposerHost: View {
    @ObservedObject var model: ComposerFocusModel

    var body: some View {
        ChatComposer(
            isFocused: $model.isFocused, text: $model.text, editText: .constant(""),
            isEnabled: model.isEnabled, canAttach: false, allowsFileAttachments: false, autofocusAllowed: true, attachmentLimit: 8,
            tray: ComposerTray(), editingMessage: nil, replyingToMessage: nil, replyAuthorName: { _ in "" },
            onCancelEditing: {}, onCancelReplying: {}, onPickerError: { _ in }, onEdit: { _, _ in true }, onSend: { _, _, _ in true }
        )
    }
}

/// the chat's draft, whose binding refuses words while a send is under way, as the composer's does
@MainActor
private final class ComposerDraftModel: ObservableObject {
    @Published var text = ""
    @Published var isFocused = false
    var refuses = false
}

private struct ComposerDraftHost: View {
    @ObservedObject var model: ComposerDraftModel

    var body: some View {
        ChatComposerField(
            text: Binding(get: { model.text }, set: { if !model.refuses { model.text = $0 } }),
            isFocused: $model.isFocused, isEnabled: true, onSubmit: {}, onPasteAttachments: nil
        )
    }
}

private struct ComposerFocusHost: View {
    @ObservedObject var model: ComposerFocusModel

    var body: some View {
        ChatComposerField(text: $model.text, isFocused: $model.isFocused, isEnabled: true, onSubmit: {}, onPasteAttachments: nil)
    }
}

/// A pasteboard that records which representations are read, standing in
/// for the Mac's, where each is made on demand by the app that copied it.
private final class RecordingPasteboard: UIPasteboard {
    private let stored: [[String: Data]]
    private(set) var reads: [String] = []
    private(set) var readAllItems = false

    init(items: [[String: Data]]) {
        stored = items
        super.init()
    }

    override var numberOfItems: Int {
        stored.count
    }

    override var types: [String] {
        stored.flatMap(\.keys)
    }

    override func types(forItemSet itemSet: IndexSet?) -> [[String]]? {
        (itemSet ?? IndexSet(integersIn: stored.indices)).map { Array(stored[$0].keys) }
    }

    override func data(forPasteboardType pasteboardType: String, inItemSet itemSet: IndexSet?) -> [Data]? {
        reads.append(pasteboardType)
        return (itemSet ?? IndexSet(integersIn: stored.indices)).compactMap { stored[$0][pasteboardType] }
    }

    override var items: [[String: Any]] {
        get {
            readAllItems = true
            reads += stored.flatMap(\.keys)
            return stored
        }
        set {}
    }
}
