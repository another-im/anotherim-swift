import Foundation
import Testing

/// The colour catalog read as JSON, so these run where SwiftUI does not.
struct ColorCatalogTests {
    static let sources = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Sources/AnotherDesign")
    static let catalog = sources.appendingPathComponent("Colors.xcassets")

    static let tones = ["terracotta", "amber", "olive", "moss", "fern", "teal", "steel", "indigo", "plum", "crimson"]

    /// Text on its background, at least WCAG AA (4.5:1) in both themes.
    static let textPairs: [(text: String, background: String)] = [
        ("onAccent", "accent"),
        ("bubbleOutgoingText", "bubbleOutgoingStart"),
        ("bubbleOutgoingText", "bubbleOutgoingEnd"),
        ("bubbleIncomingText", "bubbleIncoming"),
        ("bubbleIncomingText", "quoteBackground"),
        ("systemMessageText", "wallpaper/base")
    ] + tones.map { ("avatar/\($0)Ink", "avatar/\($0)Fill") }

    @Test(arguments: textPairs.map { "\($0.text) on \($0.background)" })
    func textIsReadable(_ pair: String) throws {
        let (text, background) = try #require(Self.textPairs.first { "\($0.text) on \($0.background)" == pair })
        for dark in [false, true] {
            let ratio = contrast(try color(text, dark: dark), try color(background, dark: dark))
            #expect(ratio >= 4.5, "\(pair) \(dark ? "dark" : "light"): \(ratio)")
        }
    }

    /// Errors are text on the system backgrounds: white, and a dark cell.
    @Test func negativeIsReadable() throws {
        #expect(contrast(try color("status/negative", dark: false), RGB(1, 1, 1)) >= 4.5)
        #expect(contrast(try color("status/negative", dark: true), RGB(0x1C / 255, 0x1C / 255, 0x1E / 255)) >= 4.5)
    }

    /// The call bar's and Accept's white on their green.
    @Test func whiteIsReadableOnPositiveFill() throws {
        #expect(contrast(try color("status/positiveFill", dark: false), RGB(1, 1, 1)) >= 4.5)
        #expect(contrast(try color("status/positiveFill", dark: true), RGB(1, 1, 1)) >= 4.5)
    }

    /// Every `Color("name", bundle: .module)` in the sources, and every tone's
    /// three sets, is in the catalog.
    @Test func everyNamedColorExists() throws {
        let code = try String(contentsOf: Self.sources.appendingPathComponent("Colors.swift"), encoding: .utf8)
        var names = code.matches(of: /Color\("([^"\\]+)", bundle/).map { String($0.1) }
        names += (1...5).map { "wallpaper/gradient\($0)" }
        names += Self.tones.flatMap { ["avatar/\($0)Fill", "avatar/\($0)Ink", "avatar/\($0)Bg"] }
        #expect(names.count > 40)
        for name in names {
            #expect(FileManager.default.fileExists(atPath: colorset(name).path), "\(name)")
        }
    }

    /// The tones in the order JIDs have always hashed into.
    @Test func tonesKeepTheirOrder() throws {
        let code = try String(contentsOf: Self.sources.appendingPathComponent("Colors.swift"), encoding: .utf8)
        #expect(code.contains("case \(Self.tones.joined(separator: ", "))"))
    }

    // MARK: - Reading the catalog

    struct RGB {
        let red, green, blue: Double
        init(_ red: Double, _ green: Double, _ blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }
    }

    func colorset(_ name: String) -> URL {
        Self.catalog.appendingPathComponent("\(name).colorset/Contents.json")
    }

    /// The set's dark (or light) colour, else its "any".
    func color(_ name: String, dark: Bool) throws -> RGB {
        struct Set: Decodable {
            struct Entry: Decodable {
                struct Appearance: Decodable { let value: String }
                struct Body: Decodable { let components: [String: String] }
                let appearances: [Appearance]?
                let color: Body
            }
            let colors: [Entry]
        }
        let set = try JSONDecoder().decode(Set.self, from: Data(contentsOf: colorset(name)))
        let wanted = dark ? "dark" : "light"
        let entry = try #require(set.colors.first { $0.appearances?.first?.value == wanted } ?? set.colors.first { $0.appearances == nil })
        let parts = try entry.color.components.mapValues(Self.component)
        return RGB(try #require(parts["red"]), try #require(parts["green"]), try #require(parts["blue"]))
    }

    /// Xcode writes "0xAB", "171" (0–255) or "0.671".
    static func component(_ text: String) throws -> Double {
        if text.hasPrefix("0x"), let byte = Int(text.dropFirst(2), radix: 16) { return Double(byte) / 255 }
        if !text.contains("."), let byte = Int(text) { return Double(byte) / 255 }
        return try #require(Double(text))
    }

    /// WCAG 2 contrast ratio.
    func contrast(_ one: RGB, _ other: RGB) -> Double {
        func linear(_ value: Double) -> Double { value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
        func luminance(_ rgb: RGB) -> Double { 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue) }
        let (lighter, darker) = (max(luminance(one), luminance(other)), min(luminance(one), luminance(other)))
        return (lighter + 0.05) / (darker + 0.05)
    }
}
