import SwiftUI
import UIKit
import XCTest
@testable import AnotherIM

/// The content cards (anotherim-js `views/rows/location-card.ts`,
/// `contact-card.ts`, `link-card.ts`): what the rows libtacky delivers are
/// read as, the rules by which a sender's link previews are shown, the
/// words a card is said in, and the rows' heights.
@MainActor
final class ContentCardsTests: XCTestCase {
    // The fixtures are web's `protocol/mock/content.ts` rows.
    private static let venue: JSONValue = [
        "timestamp": 1_000_000, "from_jid": "mari@example.org",
        "content": [
            "type": "location", "lat": 59.4372, "lon": 24.7454, "accuracy": 0, "name": "Town Hall Square",
            "address": "Raekoja plats, 10146 Tallinn, Estonia", "text": "", "uri": "https://foursquare.com/v/4b9d6a7af964a520e1a836e3",
            "body": "Town Hall Square, Raekoja plats, 10146 Tallinn, Estonia\ngeo:59.4372,24.7454"
        ]
    ]

    private static func live(until: Int64, stopped: Bool = false) -> JSONValue {
        [
            "timestamp": 2_000_000, "edited": true, "edited_ts": 92_000_000,
            "content": [
                "type": "location", "lat": 59.4401, "lon": 24.7525, "accuracy": 15, "name": "", "address": "", "text": "",
                "uri": "", "live_until": .number(Double(until)), "heading": 90, "live_stopped": .bool(stopped), "body": "geo:59.4401,24.7525;u=15"
            ]
        ]
    }

    private static let contact: JSONValue = [
        "timestamp": 3_000_000,
        "content": [
            "type": "contact", "jid": "100200301@telegram.another.im", "name": "Jaan Tamm", "tel": ["+372 5555 1234", " "],
            "body": "\u{1F464} Jaan Tamm\n+372 5555 1234\nxmpp:100200301@telegram.another.im"
        ]
    ]

    // MARK: - Decoding

    func testAPlaceIsReadWithItsNameAddressAndPage() throws {
        let message = TackyMessage(Self.venue)
        XCTAssertEqual(message.content?.type, .location)
        let location = try XCTUnwrap(message.location)
        XCTAssertEqual(location.latitude, 59.4372)
        XCTAssertEqual(location.longitude, 24.7454)
        XCTAssertEqual(location.name, "Town Hall Square")
        XCTAssertEqual(location.place, "Raekoja plats, 10146 Tallinn, Estonia")
        XCTAssertEqual(location.uri, "https://foursquare.com/v/4b9d6a7af964a520e1a836e3")
        XCTAssertFalse(location.isLive)
        XCTAssertNil(location.heading)
        XCTAssertNil(message.contactCard)
        // The fallback text is still the body, for Copy and anything not drawing the card.
        XCTAssertTrue(message.body.hasSuffix("geo:59.4372,24.7454"))
    }

    func testALiveLocationEndsAtItsTimeOrWhenStopped() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let later = microseconds(from: now) + 3_600_000_000
        let running = try XCTUnwrap(TackyMessage(Self.live(until: later)).location)
        XCTAssertTrue(running.isLive)
        XCTAssertEqual(running.heading, 90)
        XCTAssertEqual(running.accuracy, 15)
        XCTAssertFalse(running.liveEnded(now: now))
        XCTAssertTrue(running.liveEnded(now: now.addingTimeInterval(3_600)))
        XCTAssertTrue(try XCTUnwrap(TackyMessage(Self.live(until: later, stopped: true)).location).liveEnded(now: now))
    }

    func testAPlaceWithoutCoordinatesHasNoMapOrCopy() throws {
        let location = try XCTUnwrap(TackyMessage(["timestamp": 1, "content": ["type": "location", "lat": "x", "name": "Somewhere"]]).location)
        XCTAssertFalse(location.hasCoordinates)
        XCTAssertNil(ChatLocationText.coordinates(location))
        XCTAssertNil(ChatLocationText.mapsURL(location))
        XCTAssertEqual(ChatLocationText.title(location), "Somewhere")
    }

    func testAContactIsReadWithItsPhonesAndBlanksDropped() throws {
        let card = try XCTUnwrap(TackyMessage(Self.contact).contactCard)
        XCTAssertEqual(card.jid, "100200301@telegram.another.im")
        XCTAssertEqual(card.name, "Jaan Tamm")
        XCTAssertEqual(card.phones, ["+372 5555 1234"])
        XCTAssertEqual(card.displayName, "Jaan Tamm")
        XCTAssertEqual(card.addressToAdd, "100200301@telegram.another.im")

        let phones = try XCTUnwrap(TackyMessage(["timestamp": 1, "content": ["type": "contact", "tel": ["+1 555 0100"]]]).contactCard)
        XCTAssertEqual(phones.displayName, "+1 555 0100", "a card of phones alone is headed by the first")
        XCTAssertEqual(phones.addressToAdd, "+1 555 0100", "which Add contact types in, for a gateway to reach")
        XCTAssertNil(TackyMessage(["timestamp": 1, "content": ["type": "contact"]]).contactCard?.displayName)
    }

    /// every phone stands as a line of its own, which a tap copies, even on a card that names an address; one that
    /// heads the card is not said twice
    func testEveryPhoneOfAContactCardIsALineOfItsOwn() throws {
        let card = try XCTUnwrap(TackyMessage(["timestamp": 1, "content": [
            "type": "contact", "jid": "jaan@example.org", "name": "Jaan", "tel": ["+372 5555 1234", "+372 5555 9876"]
        ]]).contactCard)
        XCTAssertEqual(ChatContactCardView.addressLines(of: card), ["jaan@example.org"])
        XCTAssertEqual(ChatContactCardView.phoneLines(of: card), ["+372 5555 1234", "+372 5555 9876"])

        let phones = try XCTUnwrap(TackyMessage(["timestamp": 1, "content": ["type": "contact", "tel": ["+1 555 0100", "+1 555 0101"]]]).contactCard)
        XCTAssertEqual(ChatContactCardView.addressLines(of: phones), [])
        XCTAssertEqual(ChatContactCardView.phoneLines(of: phones), ["+1 555 0101"])
    }

    func testAPollAndATombstoneStayTheirWords() {
        let poll = TackyMessage(["timestamp": 1, "content": ["type": "poll", "body": "\u{1F4CA} Poll: Lunch?", "poll": ["question": "Lunch?"]]])
        XCTAssertEqual(poll.content?.type, .other)
        XCTAssertNil(poll.content?.card)
        XCTAssertEqual(poll.body, "\u{1F4CA} Poll: Lunch?")

        var retracted = Self.venue.objectValue
        retracted["retracted"] = true
        XCTAssertNil(TackyMessage(.object(retracted)).location)
    }

    func testAMoveOfALiveLocationIsAChangeOfTheRow() {
        let first = TackyMessage(Self.live(until: 9_000_000_000_000_000))
        var moved = Self.live(until: 9_000_000_000_000_000).objectValue
        var content = moved["content"]?.objectValue ?? [:]
        content["lat"] = 59.5
        moved["content"] = .object(content)
        XCTAssertNotEqual(first, TackyMessage(.object(moved)))
        XCTAssertEqual(first, TackyMessage(Self.live(until: 9_000_000_000_000_000)))
    }

    // MARK: - Words

    func testTheChatListSaysWhatACardIs() {
        XCTAssertEqual(ChatMessagePreview.text(for: TackyMessage(Self.venue)), "Location: Town Hall Square")
        XCTAssertEqual(ChatMessagePreview.text(for: TackyMessage(Self.live(until: 9_000_000_000_000_000))), "Live location")
        XCTAssertEqual(ChatMessagePreview.text(for: TackyMessage(Self.live(until: 9_000_000_000_000_000, stopped: true))), "Location")
        XCTAssertEqual(ChatMessagePreview.text(for: TackyMessage(Self.contact)), "Contact: Jaan Tamm")
        var own = Self.contact.objectValue
        own["is_outgoing"] = true
        XCTAssertEqual(ChatMessagePreview.text(for: TackyMessage(.object(own))), "You: Contact: Jaan Tamm")
        XCTAssertEqual(ChatMessagePreview.text(for: TackyMessage(["timestamp": 1, "content": ["type": "contact"]])), "Contact")
    }

    func testCoordinatesAndTheMapsLink() throws {
        let location = try XCTUnwrap(TackyMessage(Self.venue).location)
        XCTAssertEqual(ChatLocationText.coordinates(location), "59.4372, 24.7454")
        XCTAssertEqual(ChatLocationText.coordinatesLine(location), "59.4372, 24.7454", "no accuracy, no 'within'")
        XCTAssertEqual(ChatLocationText.degrees(-0.000_000_4), "0")
        XCTAssertEqual(ChatLocationText.degrees(13.377_712_345), "13.377712")
        XCTAssertEqual(ChatLocationText.degrees(52), "52")
        let url = try XCTUnwrap(ChatLocationText.mapsURL(location))
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        XCTAssertEqual(url.host, "maps.apple.com")
        XCTAssertEqual(items.first { $0.name == "ll" }?.value, "59.4372,24.7454")
        XCTAssertEqual(items.first { $0.name == "q" }?.value, "Town Hall Square")

        let live = try XCTUnwrap(TackyMessage(Self.live(until: 9_000_000_000_000_000)).location)
        XCTAssertEqual(ChatLocationText.coordinatesLine(live), "59.4401, 24.7525 · within 15 m")
        XCTAssertEqual(ChatLocationText.title(live), "Live location")
    }

    func testTheLiveLine() throws {
        let now = Date(timeIntervalSince1970: 1_000)
        let until = now.addingTimeInterval(3_600)
        let location = try XCTUnwrap(TackyMessage(Self.live(until: microseconds(from: until))).location)
        let format = ChatDateFormatting.timeOfDayFormatter
        XCTAssertEqual(
            ChatLocationText.liveLine(location, updated: now, now: now),
            "Live until \(format.string(from: until)) · updated \(format.string(from: now)) · heading 90°"
        )
        XCTAssertEqual(ChatLocationText.liveLine(location, updated: now, now: until), "Live location ended")
        XCTAssertNil(ChatLocationText.liveLine(try XCTUnwrap(TackyMessage(Self.venue).location), updated: now, now: now))
    }

    // MARK: - Link previews

    private static func pngURI(side: CGFloat = 4) -> String {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        }
        return "data:image/png;base64," + data.base64EncodedString()
    }

    private static func meta(_ url: String, title: String = "A page", image: String = "", site: String = "") -> JSONValue {
        ["url": .string(url), "title": .string(title), "description": "", "site": .string(site), "image": .string(image)]
    }

    func testAPreviewIsShownOnlyForALinkTheBodyHasExactly() {
        let body = "Look https://www.example.org/a and https://a.com.evil.net/x"
        let shown = LinkPreviewRules.shown(body: body, list: [
            Self.meta("https://www.example.org/a", title: "Example", site: "PayPal"),
            Self.meta("https://a.com", title: "Not in the body"),
            Self.meta("https://www.example.org/a", title: "Twice"),
            Self.meta("https://a.com.evil.net/x", title: "", image: "")
        ])
        XCTAssertEqual(shown.map(\.title), ["Example"], "a piece of a link, a repeat, and one with nothing to say are dropped")
        XCTAssertEqual(shown.first?.host, "example.org", "the headline is the address's host, never the sender's site")
        XCTAssertEqual(shown.first?.site, "PayPal")
        XCTAssertTrue(LinkPreviewRules.shown(body: "no links", list: [Self.meta("https://example.org")]).isEmpty)
        XCTAssertTrue(LinkPreviewRules.shown(body: "ftp://example.org", list: [Self.meta("ftp://example.org")]).isEmpty)
    }

    func testAtMostThreePreviewsInTheirOrder() {
        let urls = (1 ... 5).map { "https://example.org/\($0)" }
        let shown = LinkPreviewRules.shown(body: urls.joined(separator: " "), list: .array(urls.map { Self.meta($0, title: $0) }))
        XCTAssertEqual(shown.map(\.url), Array(urls.prefix(3)))
    }

    func testTheSendersTextsAreCleanedAndCut() {
        XCTAssertEqual(LinkPreviewRules.cleanText("  A\u{202E}b\u{0007}c\n\n  d\u{2066} ", max: 100), "Abc d")
        XCTAssertEqual(LinkPreviewRules.cleanText("abcdef", max: 4), "abc…")
        XCTAssertEqual(LinkPreviewRules.cleanText("ab cdef", max: 4), "ab…", "no space left before the ellipsis")
    }

    func testOnlyASmallDataPictureIsDrawn() throws {
        let png = Self.pngURI()
        XCTAssertEqual(LinkPreviewRules.safeImage(png), png)
        let preview = try XCTUnwrap(LinkPreviewRules.preview(url: "https://example.org", title: "", description: "", site: "", image: png))
        // Decoded where the row was read, not by the card's body.
        XCTAssertNotNil(LinkPreviewImageCache.cached(preview))
        XCTAssertNotNil(LinkPreviewImageCache.image(preview))
        // every read of the row finds it decoded, not decoded again
        let decoded = LinkPreviewImageCache.cached(preview)
        XCTAssertTrue(LinkPreviewImageCache.prepare(preview) === decoded)
        // Keyed by the address and the URI's length: another page's is not it.
        let other = TackyLinkPreview(url: "https://example.com", host: "example.com", site: "", title: "", summary: "", image: png)
        XCTAssertNil(LinkPreviewImageCache.cached(other))
        XCTAssertEqual(LinkPreviewRules.safeImage("https://example.org/a.png"), "", "never a URL: nothing is fetched")
        XCTAssertEqual(LinkPreviewRules.safeImage(png.replacingOccurrences(of: "image/png", with: "image/svg+xml")), "")
        XCTAssertEqual(LinkPreviewRules.safeImage("data:image/png;base64,AAAA"), "", "bytes that are no picture")
        XCTAssertEqual(LinkPreviewRules.safeImage("data:image/png;base64," + String(repeating: "A", count: 70_000)), "")

        let body = "https://example.org"
        let shown = LinkPreviewRules.shown(body: body, list: [Self.meta(body, title: "", image: png)])
        XCTAssertEqual(shown.first?.image, png, "a picture alone is something to show")
    }

    func testPreviewsAreReadOffTheRowAndNotOffATombstone() {
        let row: JSONValue = [
            "timestamp": 1, "content": ["type": "text", "body": "see https://example.org/x"],
            "link_metadata": [Self.meta("https://example.org/x", title: "X")]
        ]
        XCTAssertEqual(TackyMessage(row).linkPreviews.map(\.title), ["X"])
        var tomb = row.objectValue
        tomb["retracted"] = true
        XCTAssertTrue(TackyMessage(.object(tomb)).linkPreviews.isEmpty)
        let caption: JSONValue = [
            "timestamp": 1, "content": ["type": "media", "caption": "https://example.org/x", "attachments": [["url": "https://x/a"]]],
            "link_metadata": [Self.meta("https://example.org/x", title: "X")]
        ]
        XCTAssertEqual(TackyMessage(caption).linkPreviews.count, 1, "a caption's links count as a body's")
        XCTAssertNotEqual(TackyMessage(row), TackyMessage(["timestamp": 1, "content": ["type": "text", "body": "see https://example.org/x"]]))
    }

    // MARK: - Rows

    /// A card row's height follows from the width alone: measured twice it
    /// is the same, and its picture or avatar arriving later changes nothing.
    func testCardRowsMeasureTheSameEachTime() throws {
        let env = AppEnvironment.makeForTesting(transport: FakeTransport())
        let link: JSONValue = [
            "timestamp": 4_000_000, "content": ["type": "text", "body": "https://example.org/page"],
            "link_metadata": [[
                "url": "https://example.org/page", "title": "A page with a title long enough to wrap onto a second line",
                "description": "And a description that also runs over more than one line, cut at two", "site": "", "image": .string(Self.pngURI())
            ]]
        ]
        for fixture in [Self.venue, Self.live(until: 9_000_000_000_000_000), Self.contact, link] {
            let first = try rowHeight(fixture, env: env)
            let second = try rowHeight(fixture, env: env)
            XCTAssertEqual(first, second, accuracy: 0.5)
            XCTAssertGreaterThan(first, 60)
        }
    }

    private func rowHeight(_ fixture: JSONValue, env: AppEnvironment) throws -> CGFloat {
        let message = TackyMessage(fixture)
        let items = ChatScreenLayout.buildItems([message], isGroupChat: false, highlightedTimestamp: nil)
        guard case .message(let container) = try XCTUnwrap(items.last) else { throw XCTSkip("no message row") }
        let row = ChatMessageRow(
            avatars: env.avatars, owner: try BareJID("me@example.org"), chat: try BareJID("mari@example.org"), container: container,
            canRetry: false, canReply: true, canReact: false, canEdit: false, canRetract: false, canForward: false,
            allowsPlaintextFallback: false, replyAuthor: "", onRetry: {}, onReply: {}, onOpenReply: {}, onReact: { _ in },
            onMoreReactions: {}, onEdit: {}, onForward: {}, onDelete: {}, onPlaintextFallback: {}, onCopy: {}
        )
        let host = UIHostingController(rootView: row)
        return host.sizeThatFits(in: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)).height
    }
}
