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
    /// that go first; Shift- and Option-Return have none and break the line.
    @MainActor
    func testReturnSendsAheadOfTheTextSystem() throws {
        let view = ComposerTextView()
        var sent = 0
        view.onSubmit = { sent += 1 }
        let returns = try XCTUnwrap(view.keyCommands).filter { $0.input == "\r" }
        XCTAssertEqual(Set(returns.map(\.modifierFlags.rawValue)), Set(ComposerKeys.sendModifiers.map(\.rawValue)))
        XCTAssertTrue(returns.allSatisfy(\.wantsPriorityOverSystemBehavior))
        XCTAssertFalse(returns.contains { !$0.modifierFlags.isDisjoint(with: [.shift, .alternate]) })
        let plain = try XCTUnwrap(returns.first { $0.modifierFlags.isEmpty })
        view.perform(plain.action)
        XCTAssertEqual(sent, 1)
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

    /// Words typed while a send is still going (a forward's messages after its comment) stay in the field.
    @MainActor
    func testWordsTypedWhileASendGoesStayInTheField() throws {
        let model = ComposerFocusModel()
        model.text = "first"
        var release: CheckedContinuation<Void, Never>?
        var sent: [String] = []
        let composer = ChatComposer(
            isFocused: Binding(get: { model.isFocused }, set: { model.isFocused = $0 }),
            text: Binding(get: { model.text }, set: { model.text = $0 }),
            isEnabled: true, canAttach: false, allowsFileAttachments: false, takesKeysOnEntry: false, attachmentLimit: 8,
            tray: ComposerTray(), editingMessage: nil, replyingToMessage: nil, replyAuthorName: { _ in "" },
            onCancelBanner: {}, onPickerError: { _ in }, onEdit: { _, _ in true },
            onSend: { words, _, _ in
                sent.append(words)
                model.text = ""
                await withCheckedContinuation { release = $0 }
                return true
            }
        )
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
        window.windowScene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        window.rootViewController = UIHostingController(rootView: ComposerHost(model: model, composer: composer))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let view = try XCTUnwrap(Self.descendants(of: window).compactMap { $0 as? ComposerTextView }.first)

        view.onSubmit()
        XCTAssertTrue(Self.runLoop(until: { release != nil }), "the send started")
        XCTAssertEqual(sent, ["first"])
        view.text = "second"
        view.delegate?.textViewDidChange?(view)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        release?.resume()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        XCTAssertEqual(model.text, "second")
        XCTAssertEqual(view.text, "second")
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
}

private struct ComposerFocusHost: View {
    @ObservedObject var model: ComposerFocusModel

    var body: some View {
        ChatComposerField(text: $model.text, isFocused: $model.isFocused, isEnabled: true, onSubmit: {}, onPasteAttachments: nil)
    }
}

/// The composer over the model's draft, drawn again as it changes, as the chat screen draws it.
private struct ComposerHost: View {
    @ObservedObject var model: ComposerFocusModel
    let composer: ChatComposer

    var body: some View {
        composer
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
