import Foundation
import XCTest
@testable import AnotherIM

/// `JSONValue`: the one value type of the protocol (TACKY-MIGRATION.md §8.1).
/// Numbers are `Double` on the wire and read back as the integers they were;
/// a boolean has several spellings; keys serialise sorted so a frame is the
/// same bytes every time.
final class JSONValueTests: XCTestCase {
    // MARK: - Parse and serialise

    func testParseReadsEveryKind() throws {
        let value = try JSONValue.parse(#"{"a":[1,2.5,"x",true,null,{"b":false}]}"#)
        let expected: JSONValue = ["a": [1, 2.5, "x", true, .null, ["b": false]]]
        XCTAssertEqual(value, expected)
        // A JSON boolean is a boolean, not the number 1.
        XCTAssertEqual(value["a"][3], .bool(true))
        XCTAssertNotEqual(value["a"][3], .number(1))
        XCTAssertEqual(value["a"][0], .number(1))
        XCTAssertTrue(value["a"][4].isNull)
    }

    func testSerialisedRoundTrips() throws {
        let value: JSONValue = [
            "acc": "ann@example.org",
            "list": ["a", 1, true, .null],
            "nested": ["deep": ["x": 1.25]],
            "text": "quote \" backslash \\ newline \n tab \t control \u{01} accent é emoji 🙂"
        ]
        let text = value.serialized()
        XCTAssertEqual(try JSONValue.parse(text), value)
        XCTAssertEqual(try JSONValue.parse(Data(text.utf8)), value)
    }

    func testSerialisedSortsKeysAndIsCompact() {
        let value: JSONValue = ["b": 1, "a": 2, "c": "z", "aa": [:]]
        XCTAssertEqual(value.serialized(), #"{"a":2,"aa":{},"b":1,"c":"z"}"#)
    }

    func testSerialisedEscapes() {
        let value = JSONValue.string("a\"b\\c\nd\r\te\u{08}\u{0C}\u{01}é")
        XCTAssertEqual(value.serialized(), #""a\"b\\c\nd\r\te\b\f\u0001é""#)
    }

    func testSerialisedWritesWholeNumbersWithoutAFraction() {
        XCTAssertEqual(JSONValue.number(1).serialized(), "1")
        XCTAssertEqual(JSONValue.number(2.5).serialized(), "2.5")
        XCTAssertEqual(JSONValue(Int64(1_695_600_000_123_456)).serialized(), "1695600000123456")
        XCTAssertEqual(JSONValue.bool(true).serialized(), "true")
        XCTAssertEqual(JSONValue.null.serialized(), "null")
    }

    func testRequestFrameShape() {
        let frame = JSONValue.array(["account", "list", ["enabled": 1], 7])
        XCTAssertEqual(frame.serialized(), #"["account","list",{"enabled":1},7]"#)
    }

    func testParseRefusesWhatIsNotJSON() {
        XCTAssertThrowsError(try JSONValue.parse("nope"))
        XCTAssertThrowsError(try JSONValue.parse("{\"a\":"))
    }

    func testParseAcceptsAFragment() throws {
        XCTAssertEqual(try JSONValue.parse("\"unlocked\""), .string("unlocked"))
        XCTAssertEqual(try JSONValue.parse("42"), .number(42))
    }

    func testCodableBridgeRoundTrips() throws {
        let value: JSONValue = ["a": [1, "x", true, .null], "b": ["c": 2.5]]
        let data = try JSONEncoder().encode(value)
        XCTAssertEqual(try JSONDecoder().decode(JSONValue.self, from: data), value)
    }

    // MARK: - Booleans

    func testBooleanSpellings() {
        XCTAssertEqual(JSONValue.bool(true).bool, true)
        XCTAssertEqual(JSONValue.bool(false).bool, false)
        XCTAssertEqual(JSONValue.number(1).bool, true)
        XCTAssertEqual(JSONValue.number(0).bool, false)
        XCTAssertEqual(JSONValue.string("1").bool, true)
        XCTAssertEqual(JSONValue.string("true").bool, true)
        XCTAssertEqual(JSONValue.string("TRUE").bool, true)
        XCTAssertEqual(JSONValue.string("yes").bool, true)
        XCTAssertEqual(JSONValue.string("on").bool, true)
        XCTAssertEqual(JSONValue.string("0").bool, false)
        XCTAssertEqual(JSONValue.string("false").bool, false)
        XCTAssertEqual(JSONValue.string("").bool, false)
        XCTAssertEqual(JSONValue.null.bool, false)
        XCTAssertNil(JSONValue.string("maybe").bool)
        XCTAssertNil(JSONValue.array([]).bool)
        XCTAssertNil(JSONValue.object([:]).bool)
    }

    func testBoolValueDefaultsToFalse() {
        XCTAssertFalse(JSONValue.string("maybe").boolValue)
        XCTAssertFalse(JSONValue.null.boolValue)
        XCTAssertTrue(JSONValue.string("1").boolValue)
    }

    // MARK: - Numbers

    func testIntFromADouble() {
        XCTAssertEqual(JSONValue.number(42).int, 42)
        XCTAssertEqual(JSONValue.number(1.5).int, 1)
        XCTAssertEqual(JSONValue.number(-3).int, -3)
        XCTAssertEqual(JSONValue.bool(true).int, 1)
        XCTAssertNil(JSONValue.number(.infinity).int)
        XCTAssertNil(JSONValue.number(.nan).int)
        XCTAssertNil(JSONValue.null.int)
        XCTAssertNil(JSONValue.array([1]).int)
        XCTAssertEqual(JSONValue.null.intValue, 0)
    }

    func testIntFromAString() {
        XCTAssertEqual(JSONValue.string("7").int, 7)
        XCTAssertEqual(JSONValue.string(" 7 ").int, 7)
        XCTAssertEqual(JSONValue.string("7.9").int, 7)
        XCTAssertNil(JSONValue.string("x").int)
        XCTAssertNil(JSONValue.string("").int)
    }

    func testInt64KeepsAMicrosecondStamp() {
        let stamp: Int64 = 1_695_600_000_123_456
        XCTAssertEqual(JSONValue(stamp).int64, stamp)
        XCTAssertEqual(JSONValue.string("1695600000123456").int64, stamp)
        XCTAssertEqual(JSONValue(stamp).string, "1695600000123456")
        XCTAssertEqual(JSONValue.null.int64Value, 0)
    }

    func testDouble() {
        XCTAssertEqual(JSONValue.number(2.5).double, 2.5)
        XCTAssertEqual(JSONValue.string(" 2.5 ").double, 2.5)
        XCTAssertEqual(JSONValue.bool(true).double, 1)
        XCTAssertNil(JSONValue.string("x").double)
        XCTAssertNil(JSONValue.null.double)
    }

    // MARK: - Strings and arrays

    func testStringSpellsScalarsOut() {
        XCTAssertEqual(JSONValue.string("x").string, "x")
        XCTAssertEqual(JSONValue.number(3).string, "3")
        XCTAssertEqual(JSONValue.number(2.5).string, "2.5")
        XCTAssertEqual(JSONValue.bool(true).string, "1")
        XCTAssertEqual(JSONValue.bool(false).string, "0")
        XCTAssertNil(JSONValue.null.string)
        XCTAssertNil(JSONValue.array([]).string)
        XCTAssertEqual(JSONValue.null.stringValue, "")
        XCTAssertEqual(JSONValue.object([:]).stringValue, "")
    }

    func testStringArray() {
        XCTAssertEqual(JSONValue.array(["a", 1, true, .null, ["nested": 1]]).stringArray, ["a", "1", "1"])
        XCTAssertEqual(JSONValue.string("solo").stringArray, ["solo"])
        XCTAssertEqual(JSONValue.number(5).stringArray, ["5"])
        XCTAssertEqual(JSONValue.null.stringArray, [])
        XCTAssertEqual(JSONValue.object([:]).stringArray, [])
        XCTAssertEqual(JSONValue(["x", "y"]).stringArray, ["x", "y"])
    }

    func testSubscriptsReadNullForWhatIsNotThere() {
        let value: JSONValue = ["list": [1, 2], "map": ["k": "v"]]
        XCTAssertEqual(value["map"]["k"], "v")
        XCTAssertEqual(value["list"][1], 2)
        XCTAssertTrue(value["missing"].isNull)
        XCTAssertTrue(value["list"][5].isNull)
        XCTAssertTrue(value["list"]["k"].isNull)
        XCTAssertTrue(value["map"][0].isNull)
        XCTAssertEqual(value["list"].arrayValue.count, 2)
        XCTAssertEqual(value["map"].objectValue.count, 1)
        XCTAssertNil(value["list"].object)
        XCTAssertNil(value["map"].array)
    }

    // MARK: - Base64

    func testBase64Data() {
        let bytes = Data([1, 2, 3, 255, 0, 16])
        XCTAssertEqual(JSONValue.string(bytes.base64EncodedString()).base64Data, bytes)
        XCTAssertEqual(JSONValue.string("AQID").base64Data, Data([1, 2, 3]))
        XCTAssertEqual(JSONValue.string("").base64Data, Data())
        XCTAssertNil(JSONValue.null.base64Data)
        XCTAssertNil(JSONValue.array([]).base64Data)
        XCTAssertNil(JSONValue.object([:]).base64Data)
    }

    // MARK: - Argument building

    func testLiteralsAndInitialisers() {
        XCTAssertEqual(JSONValue(3), .number(3))
        XCTAssertEqual(JSONValue(true), .bool(true))
        XCTAssertEqual(JSONValue("s"), .string("s"))
        XCTAssertEqual(JSONValue(["k": "v"]), .object(["k": .string("v")]))
        let float: JSONValue = 1.5
        XCTAssertEqual(float, .number(1.5))
    }

    func testTheTypedInitialisersWrapTheirValue() {
        let text = "s"
        let int = 3
        let unsigned: UInt64 = 7
        let double = 2.5
        let flag = false
        XCTAssertEqual(JSONValue(text), .string("s"))
        XCTAssertEqual(JSONValue(int), .number(3))
        XCTAssertEqual(JSONValue(unsigned), .number(7))
        XCTAssertEqual(JSONValue(double), .number(2.5))
        XCTAssertEqual(JSONValue(flag), .bool(false))
    }

    func testAStampSpelledAsADecimalStringReadsAsItsWholePart() {
        XCTAssertEqual(JSONValue.string(" 1700000000.9 ").int64, 1_700_000_000)
        XCTAssertNil(JSONValue.string("soon").int64)
        XCTAssertNil(JSONValue.string("inf").int64, "not finite")
    }

    func testWhatFoundationCannotSayIsNotJSON() {
        XCTAssertThrowsError(try JSONValue.fromFoundation(Date())) {
            XCTAssertEqual($0 as? JSONValue.ParseError, .notJSON)
        }
    }

    func testTheFoundationFormKeepsWholeNumbersWholeAndTheRestAsTheyAre() throws {
        let value: JSONValue = ["n": .null, "b": true, "i": 42, "f": 1.5, "s": "x", "a": [1, "y"], "big": .number(1e19)]
        let object = try XCTUnwrap(value.foundationObject as? [String: Any])
        XCTAssertTrue(object["n"] is NSNull)
        XCTAssertEqual(object["b"] as? NSNumber, NSNumber(value: true))
        XCTAssertEqual((object["i"] as? NSNumber)?.int64Value, 42)
        XCTAssertEqual(String(cString: try XCTUnwrap(object["i"] as? NSNumber).objCType), "q", "an integer, not a double")
        XCTAssertEqual((object["f"] as? NSNumber)?.doubleValue, 1.5)
        XCTAssertEqual((object["big"] as? NSNumber)?.doubleValue, 1e19, "too big for Int64: a double")
        XCTAssertEqual(object["s"] as? String, "x")
        XCTAssertEqual((object["a"] as? [Any])?.count, 2)
        XCTAssertEqual(try JSONValue.fromFoundation(value.foundationObject), value, "and back")
    }
}
