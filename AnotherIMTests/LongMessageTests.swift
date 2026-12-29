import XCTest
@testable import AnotherIM

/// anotherim-js test/long-message.test.ts
final class LongMessageTests: XCTestCase {
    private func words(_ part: String) -> String {
        part.replacing(/\ \(\d+\/\d+\)$/, with: "")
    }

    func testTheLimitComesFromTheRefusal() {
        XCTAssertEqual(LongMessage.limit(from: "send: the element is 300000 bytes written, over the 262144 this stream's server accepts in one element"), 262_144)
        XCTAssertNil(LongMessage.limit(from: "the element is 2000000 bytes written, over the 1048576 a stanza may be"))
        XCTAssertNil(LongMessage.limit(from: ""))
    }

    func testAPartIsSixteenKilobytesOrWhatTheServerTakes() {
        XCTAssertEqual(LongMessage.partBytes(under: nil), 16384)
        XCTAssertEqual(LongMessage.partBytes(under: 262_144), 16384)
        XCTAssertEqual(LongMessage.partBytes(under: 20000), 11928)
        XCTAssertEqual(LongMessage.partBytes(under: 100), 1024)
    }

    func testWordsThatFitAreOnePartWithNoNumber() {
        XCTAssertEqual(LongMessage.split("  привет  ", bytes: 100), ["привет"])
        XCTAssertEqual(LongMessage.split("   ", bytes: 100), [])
    }

    func testCutsAtParagraphs() {
        let text = (1 ... 5).map { "Paragraph \($0). " + String(repeating: "word ", count: 1199) + "word" }.joined(separator: "\n\n")
        let parts = LongMessage.split(text, bytes: 16384)
        XCTAssertEqual(parts.count, 3)
        for (index, part) in parts.enumerated() {
            XCTAssertTrue(part.hasPrefix("Paragraph ") && part.hasSuffix(" (\(index + 1)/3)"))
            XCTAssertLessThanOrEqual(part.utf8.count, 16384)
        }
        XCTAssertEqual(parts.map(words).joined(separator: "\n\n"), text)
    }

    func testCutsAtALineThenASentenceThenAWord() {
        let lines = Array(repeating: "мясо хорошее. и ещё", count: 400).joined(separator: "\n")
        XCTAssertEqual(LongMessage.split(lines, bytes: 2048).map(words).joined(separator: "\n"), lines)
        let sentences = Array(repeating: "Норма есть норма.", count: 400).joined(separator: " ")
        let bySentence = LongMessage.split(sentences, bytes: 2048)
        XCTAssertTrue(bySentence.allSatisfy { words($0).hasSuffix("норма.") })
        XCTAssertEqual(bySentence.map(words).joined(separator: " "), sentences)
        let plain = Array(repeating: "норма", count: 3000).joined(separator: " ")
        let byWord = LongMessage.split(plain, bytes: 2048)
        XCTAssertEqual(byWord.map(words).joined(separator: " "), plain)
        XCTAssertTrue(byWord.allSatisfy { $0.utf8.count <= 2048 })
    }

    func testNeverCutsInsideACharacter() {
        let text = String(repeating: "👨‍👩‍👧‍👦👍🏽🇪🇪", count: 800)
        let parts = LongMessage.split(text, bytes: 1000)
        XCTAssertGreaterThan(parts.count, 9)
        XCTAssertTrue(parts.allSatisfy { $0.utf8.count <= 1000 })
        XCTAssertEqual(parts.map(words).joined(), text)
        XCTAssertEqual(parts.map(words).reduce(0) { $0 + $1.count }, text.count)
        // smaller than one character: each goes alone
        XCTAssertEqual(LongMessage.split("a👨‍👩‍👧‍👦👍🏽", bytes: 1).map(words), ["a", "👨‍👩‍👧‍👦", "👍🏽"])
    }

    func testRoomIsKeptForALongerNumber() {
        for bytes in [256, 40] {
            let parts = LongMessage.split(String(repeating: "x", count: 5000), bytes: bytes)
            XCTAssertGreaterThan(parts.count, 9)
            for (index, part) in parts.enumerated() {
                XCTAssertTrue(part.hasSuffix(" (\(index + 1)/\(parts.count))"))
                XCTAssertLessThanOrEqual(part.utf8.count, bytes)
            }
        }
    }

    func testAQuarterMegabyteIsCutFast() {
        let text = String(repeating: "норма мясо ", count: 13000)
        let start = ContinuousClock.now
        let parts = LongMessage.split(text, bytes: 16384)
        let took = ContinuousClock.now - start
        print("LONGSPLIT \(text.utf8.count) bytes, \(parts.count) parts, \(took)")
        XCTAssertLessThan(took, .seconds(2))
    }
}
