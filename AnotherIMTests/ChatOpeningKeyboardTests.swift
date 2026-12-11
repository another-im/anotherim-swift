import XCTest
@testable import AnotherIM

/// The keyboard's room under an opening chat's composer (ChatOpeningKeyboard.swift): the last keyboard's height
/// is kept, held until the keyboard is up, and given up when none comes.
@MainActor
final class ChatOpeningKeyboardTests: XCTestCase {
    private let suite = "ChatOpeningKeyboardTests"
    private lazy var defaults = UserDefaults(suiteName: suite) ?? .standard

    override func setUp() {
        super.setUp()
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    func testTheRoomIsTheKeyboardAboveTheBottomSafeArea() {
        XCTAssertEqual(ChatOpeningKeyboard.room(keyboardHeight: 328, bottomInset: 34), 294)
        XCTAssertEqual(ChatOpeningKeyboard.room(keyboardHeight: 0, bottomInset: 34), 0)
    }

    func testAKeyboardShownIsRememberedAndTakesTheRoomOver() {
        let keyboard = ChatOpeningKeyboard(defaults: defaults)
        keyboard.hold(280)
        XCTAssertEqual(keyboard.reserve, 280)
        keyboard.keyboardShown(height: 328, bottomInset: 34)
        XCTAssertEqual(keyboard.reserve, 0)
        XCTAssertEqual(defaults.double(forKey: ChatOpeningKeyboard.heightKey), 294)
    }

    func testNoRoomIsHeldBeforeAKeyboardWasSeenAndAHiddenOneForgetsNothing() {
        let keyboard = ChatOpeningKeyboard(defaults: defaults)
        keyboard.hold(0)
        XCTAssertEqual(keyboard.reserve, 0)
        keyboard.keyboardShown(height: 328, bottomInset: 34)
        keyboard.keyboardShown(height: 0, bottomInset: 34)
        XCTAssertEqual(defaults.double(forKey: ChatOpeningKeyboard.heightKey), 294)
    }

    func testTheRoomIsGivenUpWhenNoKeyboardComes() async throws {
        let keyboard = ChatOpeningKeyboard(defaults: defaults)
        keyboard.hold(294)
        try await Task.sleep(for: ChatOpeningKeyboard.patience + .milliseconds(300))
        XCTAssertEqual(keyboard.reserve, 0)
    }
}
