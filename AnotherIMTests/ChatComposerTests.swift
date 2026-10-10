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
}
