import Foundation
import UIKit
import XCTest
@testable import AnotherIM

/// The thumbnails decoded ahead are those of the rows a change brought, never the whole window (audit R4).
final class ThumbPrewarmTests: XCTestCase {
    private func rows(_ stamps: ClosedRange<Int64>) -> [TackyMessage] {
        stamps.map { TackyMessage(["timestamp": .number(Double($0)), "id": .string("r\($0)")]) }
    }

    func testOnlyTheRowsAChangeBroughtAreTaken() {
        let window = rows(10 ... 20)
        XCTAssertEqual(ChatViewModel.arrived(rows(5 ... 20), after: window).map(\.timestamp), [5, 6, 7, 8, 9], "an older page")
        XCTAssertEqual(ChatViewModel.arrived(rows(10 ... 22), after: window).map(\.timestamp), [21, 22], "newer rows")
        XCTAssertEqual(ChatViewModel.arrived(window, after: window).count, window.count, "a patch: the window, of which the newest are decoded")
        XCTAssertEqual(ChatViewModel.arrived(window, after: []).count, window.count)
    }

    /// a stored preview is decoded once and found again by the next cell (audit R8)
    func testAPreviewIsDecodedOnce() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: url) }
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        }
        try XCTUnwrap(picture.jpegData(compressionQuality: 0.9)).write(to: url)
        XCTAssertNil(AttachmentThumbCache.cachedPreview(at: url, sticker: false))
        let first = await AttachmentThumbCache.preview(at: url, sticker: false)
        XCTAssertNotNil(first)
        XCTAssertTrue(AttachmentThumbCache.cachedPreview(at: url, sticker: false) === first)
    }
}
