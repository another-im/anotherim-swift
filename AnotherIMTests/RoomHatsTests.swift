@testable import AnotherIM
import XCTest

final class RoomHatsTests: XCTestCase {
    /// the values anotherim-js views/hats.ts hsluvHex gives for the same angles
    func testAHueIsDrawnAsTheWebAppDrawsIt() {
        let expected: [Double: String] = [0: "ea0064", 12: "ef0007", 130: "008a21", 245: "007cc2", 330: "de00aa"]
        for (angle, hex) in expected {
            let rgb = HatColor.hsluv(angle)
            let got = [rgb.red, rgb.green, rgb.blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
            XCTAssertEqual(got, hex, "angle \(angle)")
        }
    }

    func testAnAngleFromTheWireIsFoldedAndNoneStaysNone() {
        XCTAssertEqual(HatColor.angle(370), 10)
        XCTAssertEqual(HatColor.angle(-30), 330)
        XCTAssertNil(HatColor.angle(nil))
        XCTAssertNil(HatColor.angle(.nan))
    }
}
