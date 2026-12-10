@testable import AnotherIM
import XCTest

final class AttachmentQuickLookTests: XCTestCase {
    private func opens(_ name: String) -> Bool {
        AttachmentQuickLook.opens(URL(fileURLWithPath: "/tmp/\(name)"))
    }

    func testDocumentsSoundsVideosAndPicturesOpenInQuickLook() {
        for name in ["a.pdf", "a.docx", "a.doc", "a.xlsx", "a.pptx", "a.txt", "a.mp3", "a.m4a", "a.mov", "a.mp4", "a.jpg", "a.png", "a.heic"] {
            XCTAssertTrue(opens(name), name)
        }
    }

    func testPagesAndUnknownFilesGoToTheShareSheet() {
        for name in ["a.html", "a.htm", "a.svg", "a.webarchive", "a.xml", "a", "a.zip", "a.unknownext"] {
            XCTAssertFalse(opens(name), name)
        }
    }
}
