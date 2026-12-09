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

    @MainActor
    func testTheHatsAreReadAndAHatIsPutOnThenReadAgain() async throws {
        let (backend, transport) = try await makeBackend()
        transport.answerRequests { frame in
            switch "\(frame.module) \(frame.method)" {
            case "muc hats": return [["uri": "urn:h:mod", "title": "Mod", "hue": 40]]
            case "muc assigned_hats": return [["uri": "urn:h:mod", "title": "Mod", "jid": "ann@example.org"], ["uri": "urn:h:mod", "title": "Mod"]]
            default: return ""
            }
        }
        let api = TackyAPI(backend: backend)
        let model = RoomHatsModel(owner: try BareJID("me@example.org"), room: "room@conf.example.org", api: { api })
        await model.load()
        let hat = try XCTUnwrap(model.hats?.first)
        XCTAssertEqual(model.wearers(of: hat).count, 1, "an entry with no address wears nothing")
        XCTAssertEqual(model.angle(of: hat), 40)
        await model.wear(hat, user: "bob@example.org", on: true)
        XCTAssertEqual(transport.last("muc", "assign_hat")?.args["user"], "bob@example.org")
        XCTAssertNil(model.error)
    }
}
