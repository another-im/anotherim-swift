@testable import AnotherIM
import Combine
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

// MARK: The hats over the messages

extension RoomViewModelTests {
    func testAMessageWearsItsAuthorsHatsNotThoseOfWhoeverTookTheNick() async throws {
        let (model, transport, _) = try await makeModel()
        await model.start()
        var changes = 0
        let watch = model.authors.$hats.dropFirst().sink { _ in changes += 1 }
        defer { watch.cancel() }
        let hat: JSONValue = ["uri": "https://example.org/hats#host", "title": "Ho\u{202E}st", "hue": 130]
        let wears = args(["nick": "bob", "occupant": ["nick": "bob", "role": "participant", "occupant_id": "B", "hats": [hat]]])
        transport.emit("muc", "Presence", wears)
        await eventually { !model.authors.hats.isEmpty }
        XCTAssertEqual(model.authors.hats(for: message(nick: "bob", id: "B")).map(\.title), ["Host"])
        XCTAssertEqual(model.authors.hats(for: message(nick: "robert", id: "B")).count, 1, "by the id under any nick")
        XCTAssertEqual(model.authors.hats(for: message(nick: "bob", id: "A")), [], "the nick's last owner")
        XCTAssertEqual(model.authors.hats(for: message(nick: "ann", id: "")), [])

        transport.emit("muc", "Presence", args(["nick": "ann", "occupant": ["nick": "ann", "role": "participant", "show": "away"]]))
        await eventually { model.state.occupants["ann"]?.show == "away" }
        try await Task.sleep(for: RoomViewModel.steadyGap * 2)
        XCTAssertEqual(changes, 1, "a presence that moves no hat tells no row")

        transport.emit("muc", "Presence", args(["nick": "ann", "occupant": ["nick": "ann", "role": "participant", "hats": [hat]]]))
        transport.emit("muc", "Presence", args(["nick": "bob", "occupant": ["nick": "bob", "role": "participant", "occupant_id": "B"]]))
        await eventually { model.authors.hats["B"] == nil }
        XCTAssertEqual(model.authors.hats(for: message(nick: "ann", id: "")).count, 1, "a room without ids, by the nick")
    }

    private func message(nick: String, id: String) -> TackyMessage {
        TackyMessage(["jid": "team@conf.example.org?join", "from_jid": .string("team@conf.example.org/\(nick)"), "nick": .string(nick), "occupant_id": .string(id)])
    }
}
