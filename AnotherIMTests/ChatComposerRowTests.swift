@testable import AnotherIM
import XCTest

final class ChatComposerRowTests: XCTestCase {
    func testAButtonIsAsTallAsAOneLineFieldAtLeast() {
        let line = ceil(ChatComposerField.font.lineHeight) + 2 * SharedStyle.Composer.fieldPadding
        XCTAssertEqual(ChatComposer.row(28), max(28, line))
        XCTAssertEqual(ChatComposer.row(line - 1), line)
    }

    func testAButtonTallerThanTheFieldKeepsItsColumn() {
        XCTAssertEqual(ChatComposer.row(200), 200)
    }
}
