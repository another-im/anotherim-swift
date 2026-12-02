import XCTest
@testable import AnotherIM

/// anotherim-js `formatXml`: the stored stanza laid out one element a line
final class MessageXMLTests: XCTestCase {
    func testElementsGoOneALineAndTextStaysWithItsElement() {
        let stanza = "<message to='a@b' type='chat'><body>hi there</body><active xmlns='http://jabber.org/protocol/chatstates'/></message>"
        let lines = [
            "<message to='a@b' type='chat'>",
            "  <body>hi there</body>",
            "  <active xmlns='http://jabber.org/protocol/chatstates'/>",
            "</message>"
        ]
        XCTAssertEqual(MessageXMLSheet.formatted(stanza), lines.joined(separator: "\n"))
    }

    func testWhatIsNotWellFormedComesBackAsItWas() {
        XCTAssertEqual(MessageXMLSheet.formatted("<message><body>x</body>"), "<message><body>x</body>")
        XCTAssertEqual(MessageXMLSheet.formatted("</message>"), "</message>")
        XCTAssertEqual(MessageXMLSheet.formatted(""), "")
    }
}
