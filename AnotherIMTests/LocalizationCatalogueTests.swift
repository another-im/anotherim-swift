import Foundation
import XCTest
@testable import AnotherIM

/// Localizable.xcstrings against the code: every key a
/// `String(localized: "Key", defaultValue: …)` names is in the catalogue with
/// an English value, and the counted strings choose their noun by the count.
/// Xcode adds a key it extracts only when the project is built in its window;
/// a key written and built from the command line stays out until then, and a
/// translator never sees it.
final class LocalizationCatalogueTests: XCTestCase {
    /// The checkout this test file was compiled from: the simulator reads the
    /// Mac's file system.
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    private static let sourceDirectories = ["AnotherIM", "AnotherIMShared", "AnotherIMNotificationService"]

    private func catalogue() throws -> [String: [String: Any]] {
        let url = Self.root.appendingPathComponent("AnotherIM/Resources/Strings/Localizable.xcstrings")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("the checkout is not readable from here: \(url.path)")
        }
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return try XCTUnwrap(json?["strings"] as? [String: [String: Any]])
    }

    /// The literal keys of `String(localized: "…"`, each with the first
    /// file:line naming it. An interpolated key is no catalogue key and is left out.
    private func keysInCode() throws -> [String: String] {
        let pattern = try NSRegularExpression(pattern: #"String\(\s*localized:\s*"([^"\\]+)""#)
        var keys: [String: String] = [:]
        for directory in Self.sourceDirectories {
            let base = Self.root.appendingPathComponent(directory)
            guard let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil) else { continue }
            for case let file as URL in files where file.pathExtension == "swift" {
                let source = try String(contentsOf: file, encoding: .utf8)
                let range = NSRange(source.startIndex..., in: source)
                for match in pattern.matches(in: source, range: range) {
                    guard let keyRange = Range(match.range(at: 1), in: source) else { continue }
                    let key = String(source[keyRange])
                    guard keys[key] == nil else { continue }
                    let line = source[..<keyRange.lowerBound].reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
                    keys[key] = "\(directory)/\(file.path.dropFirst(base.path.count + 1)):\(line)"
                }
            }
        }
        return keys
    }

    func testEveryKeyInCodeIsInTheCatalogue() throws {
        let strings = try catalogue()
        let keys = try keysInCode()
        XCTAssertGreaterThan(keys.count, 500, "the scan found too few keys to be reading the sources")
        let missing = keys.filter { strings[$0.key] == nil }.sorted { $0.key < $1.key }
        XCTAssertTrue(
            missing.isEmpty,
            "\(missing.count) keys missing from Localizable.xcstrings:\n"
                + missing.map { "\($0.key)  (\($0.value))" }.joined(separator: "\n")
        )
    }

    func testEveryKeyHasAnEnglishValue() throws {
        let strings = try catalogue()
        let bare = strings.filter { _, entry in
            let localizations = entry["localizations"] as? [String: Any]
            return localizations?["en"] == nil
        }
        XCTAssertTrue(bare.isEmpty, "keys with no English value: \(bare.keys.sorted())")
    }

    // MARK: Plurals

    func testCountedStringsTakeTheSingular() {
        let one = 1
        XCTAssertEqual(String(localized: "Rooms.status.people", defaultValue: "\(one) people"), "1 person")
        XCTAssertEqual(String(localized: "Rooms.join.people", defaultValue: "\(one) people"), "1 person")
        XCTAssertEqual(String(localized: "Rooms.new.inviting", defaultValue: "\(one) people will be invited."), "1 person will be invited.")
        XCTAssertEqual(String(localized: "Stickers.pack.count", defaultValue: "\(one) stickers"), "1 sticker")
        XCTAssertEqual(
            String(localized: "Rooms.status.members", defaultValue: "\(one) members, \(one) online"),
            "1 member, 1 online"
        )
    }

    func testCountedStringsTakeThePlural() {
        let three = 3, one = 1
        XCTAssertEqual(String(localized: "Rooms.status.people", defaultValue: "\(three) people"), "3 people")
        XCTAssertEqual(String(localized: "Rooms.typing.many", defaultValue: "\(three) people are typing…"), "3 people are typing…")
        XCTAssertEqual(
            String(localized: "Rooms.status.members", defaultValue: "\(three) members, \(one) online"),
            "3 members, 1 online"
        )
    }
}
