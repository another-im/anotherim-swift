@testable import AnotherIM
import Combine
import SwiftUI
import XCTest

final class RoomHatsTests: XCTestCase {
    /// the values anotherim-js views/hats.ts hsluvHex gives for the same angles
    func testAHueIsDrawnAsTheWebAppDrawsIt() {
        let expected: [Double: String] = [0: "ea0064", 12: "ef0007", 130: "008a21", 245: "007cc2", 330: "de00aa"]
        for (angle, hex) in expected {
            XCTAssertEqual(self.hex(HatColor.hsluv(angle)), hex, "angle \(angle)")
        }
    }

    func testAnAngleFromTheWireIsFoldedAndNoneStaysNone() {
        XCTAssertEqual(HatColor.angle(370), 10)
        XCTAssertEqual(HatColor.angle(-30), 330)
        XCTAssertNil(HatColor.angle(nil))
        XCTAssertNil(HatColor.angle(.nan))
    }

    /// the values libtacky's color.tcl, which anotherim-js asks, gives for the same addresses
    func testAHatWithoutAHueTakesItsAddressesColourAsTheWebAppDoes() {
        let expected = [
            "https://example.org/hats#night": (20.4620361328125, "d14900"),
            "urn:uuid:6f1c1a52-3f0e-4b3c-9d53-0d2f7a1f6a10": (256.036376953125, "0073ec"),
            "https://example.org/шапка": (257.8546142578125, "0070f9")
        ]
        for (uri, (angle, hex)) in expected {
            let hat = Self.hat("Night watch", uri: uri)
            XCTAssertEqual(HatColor.angle(hat), angle, accuracy: 1e-9, uri)
            XCTAssertEqual(self.hex(HatColor.hsluv(HatColor.angle(hat))), hex, uri)
        }
        XCTAssertEqual(HatColor.angle(Self.hat("Host", hue: 370)), 10, "the room's own hue first")
    }

    // MARK: Beside a name

    @MainActor
    func testHatsAreShownWholeOrNotAtAllAndTheNameFirst() {
        let hats = ["Gardener", "Keeper of the keys", "Night watch", "Host", "Cook"].map { Self.hat($0) }
        for size in [DynamicTypeSize.large, .accessibility3] {
            for worn in 1...hats.count {
                let line = Self.line("owl", Array(hats.prefix(worn)), size)
                let tags = hats.prefix(min(worn, 3)).map { Self.size(HatTag(title: $0.title, angle: 0), size).width }
                let more = worn > 3 ? Self.size(HatTag(title: "+\(worn - 3)", angle: nil), size).width : nil
                let name = Self.size(Self.name("owl"), size).width
                // best first: three hats and "+N", three hats, two and "+N", …, the name alone
                let whole = (0...tags.count).reversed().flatMap { shown in
                    [more.map { tags.prefix(shown) + [$0] }, Array(tags.prefix(shown))].compactMap { $0 }
                }
                .map { $0.reduce(name) { $0 + SharedStyle.Space.x4 + $1 } }
                for width in stride(from: name.rounded(.up), through: whole.reduce(0, max) + 20, by: 7) {
                    let fits = min(whole.first { $0 <= width + 1 } ?? name, width)
                    let drawn = Self.size(line, size, width: width).width
                    XCTAssertEqual(drawn, fits, accuracy: 1, "\(worn) hats in \(width) at \(size)")
                    XCTAssertEqual(Self.size(line, size, width: drawn).width, drawn, accuracy: 0.01, "the bubble, as wide as its line, draws the same line")
                }
            }
        }
    }

    /// the bubble is as wide as the line it measured, then draws the line in that width: rounding must not cost a hat
    @MainActor
    func testTheBubbleDrawsTheHatsItMeasured() throws {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = UIWindow(windowScene: try XCTUnwrap(scene))
        defer { window.isHidden = true }
        for count in 1...24 {
            let nick = String("owl in the garden at night".prefix(count))
            let line = Self.line(nick, [Self.hat("Gardener"), Self.hat("Host")], .large)
            var drawn = CGFloat.zero
            let bubble = ChatBubbleColumn {
                line.onGeometryChange(for: CGFloat.self, of: \.size.width) { drawn = $0 }
                    .padding(.horizontal, SharedStyle.Bubble.side)
            }
            window.frame = CGRect(x: 0, y: 0, width: 393, height: 200)
            window.rootViewController = UIHostingController(rootView: bubble.dynamicTypeSize(.large))
            window.isHidden = false
            window.layoutIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertEqual(drawn, Self.size(line, .large).width, accuracy: 0.5, nick)
        }
    }

    @MainActor
    func testHatsDoNotChangeTheLinesHeight() {
        let hats = [Self.hat("Gardener"), Self.hat("حارس الليل"), Self.hat("ผู้ดูแล 🎩")]
        for size in [DynamicTypeSize.large, .accessibility3] {
            let bare = Self.size(Self.line("owl", [], size), size, width: 300).height
            let tag = Self.size(HatTag(title: "Gardener", angle: 130), size).height
            print("hats at \(size): the name's line \(bare), a tag \(tag)")
            XCTAssertLessThanOrEqual(tag, bare, "a tag stays within the name's line")
            for hat in hats {
                XCTAssertEqual(Self.size(Self.line("owl", [hat], size), size, width: 300).height, bare, "\(hat.title) at \(size)")
            }
            XCTAssertEqual(Self.size(Self.line("owl", hats + hats, size), size, width: 2000).height, bare)
        }
    }

    /// every hue and the grey "+N" on the tag's own fill, over the bubble and over the chat under a sticker's row
    @MainActor
    func testATagReads() {
        for style in [UIUserInterfaceStyle.light, .dark] {
            for ground in [HatColor.Ground.bubble, .chat] {
                var hues: [Double] = [], greys: [Double] = []
                for accent in AppAccent.allCases {
                    let traits = UITraitCollection { $0.userInterfaceStyle = style; $0.appAccent = accent }
                    let shown = { (color: Color) in Self.channels(color, traits) }
                    let base = shown(SharedStyle.Colors.ChatBackground.base)
                    // the chat's ground is washed from its top to its middle
                    let under = ground == .bubble
                        ? [shown(SharedStyle.Colors.Chat.inbound)]
                        : [base, Self.over(shown(SharedStyle.Colors.ChatBackground.overlay), base)]
                    for back in under {
                        let reads = { (angle: Double?) -> Double in
                            let words = shown(HatColor.words(angle, on: ground))
                            return Self.contrast(words, Self.over(Array(words.prefix(3)) + [HatColor.tagFill], back))
                        }
                        hues += (0..<360).map { reads(Double($0)) }
                        greys.append(reads(nil))
                    }
                }
                let all = hues + greys
                print("hat tag, \(style == .dark ? "dark" : "light") \(ground): hues \(hues.min() ?? 0)...\(hues.max() ?? 0), +N \(greys.min() ?? 0)...\(greys.max() ?? 0)")
                XCTAssertGreaterThanOrEqual(all.min() ?? 0, 4.5, "\(style.rawValue) \(ground)")
            }
        }
    }

    /// red, green, blue and alpha as the traits show the colour
    private static func channels(_ color: Color, _ traits: UITraitCollection) -> [Double] {
        var red = CGFloat.zero, green = CGFloat.zero, blue = CGFloat.zero, alpha = CGFloat.zero
        UIColor(color).resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return [red, green, blue, alpha].map(Double.init)
    }

    private static func over(_ top: [Double], _ back: [Double]) -> [Double] {
        (0..<3).map { top[$0] * top[3] + back[$0] * (1 - top[3]) } + [1]
    }

    /// wcag 2's
    private static func contrast(_ first: [Double], _ second: [Double]) -> Double {
        let light = [first, second].map { color in
            let linear = color.prefix(3).map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
        }
        return (max(light[0], light[1]) + 0.05) / (min(light[0], light[1]) + 0.05)
    }

    private static func hat(_ title: String, uri: String = "https://example.org/hats#a", hue: Double? = nil) -> TackyTypes.Hat {
        TackyTypes.Hat(hue: hue, title: title, uri: uri)
    }

    @MainActor
    private static func name(_ name: String) -> some View {
        Text(name).font(SharedStyle.Fonts.messageSender).lineLimit(1)
    }

    @MainActor
    private static func line(_ name: String, _ hats: [TackyTypes.Hat], _ size: DynamicTypeSize) -> some View {
        HatsBesideName(hats: hats, spoken: name) { Self.name(name) }
    }

    @MainActor
    private static func size(_ view: some View, _ size: DynamicTypeSize, width: CGFloat = 5000) -> CGSize {
        UIHostingController(rootView: view.dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: width, height: 5000))
    }

    private func hex(_ rgb: HatColor.Row) -> String {
        [rgb.red, rgb.green, rgb.blue].map { String(format: "%02x", Int(($0 * 255).rounded())) }.joined()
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
