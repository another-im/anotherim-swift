import Foundation
import ImageIO

// The rows libtacky (1.1.5, 1.1.6) delivers as something other than words:
// a shared place (`location`), a shared contact (`contact`), and the link
// previews a sender attached to the words (XEP-0511, `link_metadata`). Read
// off the wire here, beside `Wire.swift`, which is long enough already; the
// chat draws them as cards (Screens/Chat/Cards). A poll stays its fallback
// body: the app draws no poll.

/// A shared place (XEP-0080 in the message, or a body that is only a geo:
/// URI; libtacky's content `location`), and since libtacky 1.1.5 a venue's
/// name, address and page, and a live location (https://ns.another.im/live-location/0).
struct TackyLocation: Equatable, Sendable {
    /// WGS84 degrees; `nil` when the row does not carry a readable pair.
    let latitude: Double?
    let longitude: Double?
    /// Horizontal accuracy in metres; 0 when not known.
    let accuracy: Double
    /// The place's name (a venue's title), `""` for none.
    let name: String
    /// The street, locality, postal code and country joined, `""` for none.
    let address: String
    /// XEP-0080's free description of the place, `""` for none.
    let text: String
    /// A page about the place, http or https only (libtacky checks), `""` for none.
    let uri: String
    /// A live location's end, in microseconds; 0 for a still place.
    let liveUntil: Int64
    /// The sender stopped sharing before `liveUntil`.
    let liveStopped: Bool
    /// Degrees from north, when the live location told one.
    let heading: Int?

    init(_ value: JSONValue) {
        let lat = value["lat"].double
        let lon = value["lon"].double
        if let lat, let lon, lat.isFinite, lon.isFinite {
            latitude = lat
            longitude = lon
        } else {
            latitude = nil
            longitude = nil
        }
        // A peer's geo: URI may say u=1e30 or Inf (libtacky bounds only
        // <geoloc/>'s); kept within its bound so no Int() of it can trap.
        let accuracy = value["accuracy"].double ?? 0
        self.accuracy = accuracy.isFinite && accuracy > 0 ? min(accuracy, 1e9) : 0
        name = value["name"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        address = value["address"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        text = value["text"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        uri = value["uri"].stringValue
        liveUntil = value["live_until"].int64Value
        liveStopped = value["live_stopped"].boolValue
        heading = value["heading"].isNull ? nil : value["heading"].int
    }

    var hasCoordinates: Bool {
        latitude != nil && longitude != nil
    }

    /// The line under the name: the address, else the description
    /// (location-card.ts reads `address || text`).
    var place: String {
        address.isEmpty ? text : address
    }

    var isLive: Bool {
        liveUntil > 0
    }

    /// A live location whose sender stopped it or whose end has passed: no
    /// stop comes when the sender's phone died, so the clock decides too
    /// (docs/protocol/live-location-0.md §4).
    func liveEnded(now: Date = Date()) -> Bool {
        isLive && (liveStopped || liveUntil <= microseconds(from: now))
    }
}

/// A shared contact (https://ns.another.im/contact/0; libtacky's content `contact`):
/// what the sender's card names. The name is only the sender's word.
struct TackyContactCard: Equatable, Sendable {
    /// The contact's bare JID, `""` when the card names only phones.
    let jid: String
    let name: String
    /// The phone numbers as given, blanks left out.
    let phones: [String]

    init(_ value: JSONValue) {
        jid = value["jid"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        name = value["name"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        phones = value["tel"].stringArray
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// The card's headline: the name, else the JID, else the first phone
    /// (contact-card.ts); `nil` when the card names nothing at all.
    var displayName: String? {
        [name, jid, phones.first ?? ""].first { !$0.isEmpty }
    }

    /// What Add contact types into the sheet: the JID, or for phones alone
    /// the first phone, which a gateway may reach (contact-card.ts).
    var addressToAdd: String {
        jid.isEmpty ? (phones.first ?? "") : jid
    }
}

/// The card a row's content is drawn as, for the kinds this app draws.
enum TackyContentCard: Equatable, Sendable {
    case location(TackyLocation)
    case contact(TackyContactCard)

    init?(type: TackyContentType, _ value: JSONValue) {
        switch type {
        case .location: self = .location(TackyLocation(value))
        case .contact: self = .contact(TackyContactCard(value))
        default: return nil
        }
    }
}

extension TackyMessage {
    /// A shared place, drawn as the location card.
    var location: TackyLocation? {
        guard !retracted, case .location(let location) = content?.card else { return nil }
        return location
    }

    /// A shared contact, drawn as the contact card.
    var contactCard: TackyContactCard? {
        guard !retracted, case .contact(let card) = content?.card else { return nil }
        return card
    }
}

// MARK: - Link previews

/// One link preview as a card draws it (link-card.ts `ShownPreview`): its
/// texts cleaned and cut, its picture only a `data:` URI that passed
/// `LinkPreviewRules.safeImage`. Nothing in it was fetched by this device.
struct TackyLinkPreview: Equatable, Sendable {
    let url: String
    /// The address's own host, `www.` dropped: the headline, never the
    /// sender's `site` text, so no card reads "PayPal" over another site.
    let host: String
    let site: String
    let title: String
    let summary: String
    /// A `data:image/...;base64,` URI, or `""`.
    let image: String
}

/// The rules of anotherim-js `views/rows/link-card.ts`, by which a sender's
/// `link_metadata` becomes the cards under a message, and of
/// `state/link-previews.ts`, by which the composer finds the link it offers.
enum LinkPreviewRules {
    /// At most this many cards under one message.
    static let maxPreviews = 3
    static let maxTitle = 200
    static let maxDescription = 400
    static let maxSite = 80
    /// The longest `data:` URI drawn: a little over the 32 KiB thumbnail libtacky attaches, base64'd.
    static let maxImageURI = 64 * 1024
    /// The most pixels a picture may declare: a 48 KB GIF can declare a
    /// canvas that costs its whole size to decode (web's audit L15).
    static let maxImagePixels = 10_000_000

    private static let imagePrefixes = ["png", "jpeg", "gif", "webp"].map { "data:image/\($0);base64," }

    // One detector for every row: making one compiles its patterns.
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// The previews of a row worth a card, in order: an http(s) address the
    /// body has, exactly as typed or as linked (a body linking
    /// `https://a.com.evil.net/` admits no card for `https://a.com`), once
    /// each, with something to say beyond the address; at most `maxPreviews`.
    static func shown(body: String, list: JSONValue) -> [TackyLinkPreview] {
        let entries = list.arrayValue
        guard !entries.isEmpty, !body.isEmpty else { return [] }
        let links = webLinks(in: body).reduce(into: Set<String>()) { links, link in
            links.insert(link.typed)
            links.insert(link.url)
        }
        var out: [TackyLinkPreview] = []
        var seen = Set<String>()
        for entry in entries {
            guard out.count < maxPreviews else { break }
            let url = entry["url"].stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !url.isEmpty, !seen.contains(url), links.contains(url),
                  let preview = preview(url: url, title: entry["title"].stringValue, description: entry["description"].stringValue,
                                        site: entry["site"].stringValue, image: entry["image"].stringValue)
            else { continue }
            seen.insert(url)
            out.append(preview)
        }
        return out
    }

    /// One preview made fit to draw: an http(s) address, the texts cleaned,
    /// the picture checked; `nil` when it says nothing beyond the address.
    static func preview(url: String, title: String, description: String, site: String, image: String) -> TackyLinkPreview? {
        guard let host = webHost(url) else { return nil }
        let title = cleanText(title, max: maxTitle)
        let summary = cleanText(description, max: maxDescription)
        let image = safeImage(image)
        guard !title.isEmpty || !summary.isEmpty || !image.isEmpty else { return nil }
        let preview = TackyLinkPreview(url: url, host: host, site: cleanText(site, max: maxSite), title: title, summary: summary, image: image)
        // Decoded now, where the row is read, rather than in a card's body.
        if !image.isEmpty { LinkPreviewImageCache.prepare(preview) }
        return preview
    }

    /// The http and https links of a text, as typed and as the detector
    /// reads them, in order.
    static func webLinks(in text: String) -> [(typed: String, url: String)] {
        guard let detector, !text.isEmpty else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: range).compactMap { match in
            guard let url = match.url, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let typedRange = Range(match.range, in: text)
            else { return nil }
            return (String(text[typedRange]), url.absoluteString)
        }
    }

    /// The first https address the words have, as typed; `""` for none
    /// (link-previews.ts `firstHttpsLink`): what the composer offers a
    /// preview of, and what libtacky's send would fetch.
    static func firstHttpsLink(_ text: String) -> String {
        webLinks(in: text).first { $0.typed.lowercased().hasPrefix("https://") }?.typed ?? ""
    }

    /// The host an http(s) address names, `www.` dropped; `nil` for any other address.
    static func webHost(_ url: String) -> String? {
        guard let components = URLComponents(string: url),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty
        else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// A sender's text made one tidy line: no controls or bidi embeddings and
    /// overrides that would turn the card's words around, runs of space
    /// folded, cut to `max` characters with an ellipsis.
    static func cleanText(_ text: String, max: Int) -> String {
        let kept = text.unicodeScalars.filter { !isStripped($0) }
        let folded = String(String.UnicodeScalarView(kept))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard folded.count > max else { return folded }
        let cut = folded.prefix(max - 1)
        return String(cut).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func isStripped(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        // The newline and the tab stay, as whitespace the fold turns into a space.
        case 0x09, 0x0A: return false
        case 0x00 ... 0x1F, 0x7F ... 0x9F, 0x200E, 0x200F, 0x202A ... 0x202E, 0x2066 ... 0x2069: return true
        default: return false
        }
    }

    /// The picture of a preview, or `""` unless it is a `data:` PNG, JPEG,
    /// GIF or WebP small enough in bytes and in the pixels its header
    /// declares. The header is read, the picture is not decoded.
    static func safeImage(_ uri: String) -> String {
        guard uri.count <= maxImageURI, imageData(uri) != nil else { return "" }
        return uri
    }

    /// The bytes of an allowed `data:` picture whose size is within bounds, else `nil`.
    static func imageData(_ uri: String) -> Data? {
        guard let prefix = imagePrefixes.first(where: { uri.hasPrefix($0) }),
              let data = Data(base64Encoded: String(uri.dropFirst(prefix.count))),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width * height <= maxImagePixels
        else { return nil }
        return data
    }
}
