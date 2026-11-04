import Foundation
import XCTest
@testable import AnotherIM

/// The debug log: a line is written with its fields sorted and kept on one
/// line, and is in the exported file once the writes are flushed.
final class AppLoggerTests: XCTestCase {
    func testALoggedLineIsInTheExportOnceFlushed() async throws {
        let logger = AppLogger()
        let marker = "marker-\(UUID().uuidString)"
        logger.log("[test]", .info, marker, ["zeta": "a\nb", "alpha": "1"], ("context", 42))
        logger.flush()
        let exported = try await logger.exportLogURL()
        let url = try XCTUnwrap(exported)
        let text = try String(contentsOf: url, encoding: .utf8)
        let line = try XCTUnwrap(text.split(separator: "\n").first { $0.contains(marker) })
        XCTAssertTrue(line.contains("[INFO] [test] \(marker) alpha=1 zeta=a\\nb context=42"), String(line))
    }
}
