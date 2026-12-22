import Foundation

/// What a bubble's words lead to: the addresses in them and the mentions
/// (anotherim-js views/linkify.ts). An address is found by the system's
/// detector and kept only as `http`, `https`, `mailto` or `xmpp`; one
/// without a scheme only where it plainly names a site, so `main.rs`,
/// `user.id` and a JID stay words. A mention's link is no address: it
/// carries the mention's `xmpp:` URI under `mentionScheme`, which the chat
/// opens as the person's card, never handing it to the system. A hidden
/// link's words (https://ns.another.im/spans/0) carry their address under
/// `hiddenScheme`, so the chat asks before it opens, the address shown;
/// a spoiler's words carry `veilURL`, which shows them.
enum BodyLinks {
    static let mentionScheme = "anotherim-mention"
    static let hiddenScheme = "anotherim-hidden"
    static let veilURL = URL(string: "anotherim-veil:show")
    /// the most spans of one message drawn, libtacky's own limit
    static let maxSpans = 64

    /// What a span makes of the words under it.
    enum SpanMark: Equatable {
        case spoiler
        /// the address the words stand for
        case link(URL)
    }

    struct Span: Equatable {
        let range: Range<String.Index>
        let mark: SpanMark
    }

    /// the most mentions of one message drawn: the list is the sender's, a message names far fewer
    static let maxMentions = 256

    /// The link a mention's words carry, nil where it names nobody to open:
    /// the whole room, a role, or an occupant id of someone not in the room.
    static func mentionURL(_ mention: TackyTypes.Mention) -> URL? {
        guard mention.kind ?? .user == .user, !mention.uri.isEmpty else { return nil }
        return carrying(mention.uri, scheme: mentionScheme)
    }

    /// The `xmpp:` URI a mention's link carries.
    static func mentionURI(of url: URL) -> String? {
        carried(by: url, scheme: mentionScheme)
    }

    /// The link a hidden link's words carry.
    static func hiddenURL(_ address: URL) -> URL? {
        carrying(address.absoluteString, scheme: hiddenScheme)
    }

    /// The address a hidden link's words stand for.
    static func hiddenAddress(of url: URL) -> URL? {
        carried(by: url, scheme: hiddenScheme).flatMap(URL.init(string:))
    }

    private static func carrying(_ text: String, scheme: String) -> URL? {
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics).flatMap { URL(string: "\(scheme):\($0)") }
    }

    private static func carried(by url: URL, scheme: String) -> String? {
        guard url.scheme == scheme else { return nil }
        return String(url.absoluteString.dropFirst(scheme.count + 1)).removingPercentEncoding
    }

    // MARK: Spans

    /// The row's hidden links and spoilers where they stand in `body`, in
    /// order: one outside the text, empty, cutting a character or over one
    /// before it is left out, and so is a link to anything but `schemes`
    /// (anotherim-js linkify.ts `spanRanges`).
    static func spans(_ spans: [TackyTypes.Span], in body: String) -> [Span] {
        guard !spans.isEmpty else { return [] }
        let places = Array(body.unicodeScalars.indices) + [body.endIndex]
        var out: [Span] = []
        for span in spans.prefix(maxSpans).sorted(by: { $0.begin < $1.begin }) {
            guard span.begin >= 0, span.end > span.begin, span.end < places.count,
                  let low = places[span.begin].samePosition(in: body), let high = places[span.end].samePosition(in: body),
                  low >= out.last?.range.upperBound ?? body.startIndex
            else { continue }
            switch span.kind {
            case "spoiler":
                out.append(Span(range: low ..< high, mark: .spoiler))

            case "link":
                guard let href = span.href, let address = URL(string: href), let scheme = address.scheme?.lowercased(),
                      schemes.contains(scheme)
                else { continue }
                out.append(Span(range: low ..< high, mark: .link(address)))

            default:
                continue
            }
        }
        return out
    }

    /// What a span's words are drawn with: a spoiler's not at all, on a
    /// wash, until tapped; a hidden link's as an address is.
    static func attributes(_ mark: SpanMark, ink: StyledInk) -> AttributeContainer {
        var container = AttributeContainer()
        switch mark {
        case .spoiler:
            container.link = veilURL
            container.foregroundColor = .clear
            container.backgroundColor = ink.veil

        case .link(let address):
            container.link = hiddenURL(address)
            container.foregroundColor = ink.mention
            if ink.underlinesLinks { container.underlineStyle = .single }
        }
        return container
    }

    static func isVeiled(_ text: AttributedString) -> Bool {
        text.runs.contains { $0.link == veilURL }
    }

    /// The text with its spoilers shown.
    static func unveiled(_ text: AttributedString) -> AttributedString {
        var out = text
        for run in text.runs where run.link == veilURL {
            out[run.range].link = nil
            out[run.range].foregroundColor = nil
            out[run.range].backgroundColor = nil
        }
        return out
    }

    /// The text as it is said aloud and in one line: a spoiler's words not in it.
    static func veiled(_ body: String, spans: [TackyTypes.Span]) -> String {
        let hidden = Self.spans(spans, in: body).filter { $0.mark == .spoiler }
        guard !hidden.isEmpty else { return body }
        var out = ""
        var at = body.startIndex
        for span in hidden {
            out += body[at ..< span.range.lowerBound]
            out += String(body[span.range].map { $0.isWhitespace ? $0 : veilCharacter })
            at = span.range.upperBound
        }
        return out + body[at...]
    }

    static let veilCharacter: Character = "▒"

    /// A veiled text for VoiceOver: "Spoiler" where its words are.
    static func spoken(_ text: AttributedString) -> String {
        text.runs.map { run in
            run.link == veilURL ? ChatMessagePreview.spoilerWord("") : String(text[run.range].characters)
        }
        .joined()
    }

    /// A body as written: its mentions in bold and tinted, its addresses
    /// as links, a mention winning over an address it overlaps, a span
    /// over both.
    static func plain(_ body: String, mentions: [TackyTypes.Mention], spans: [TackyTypes.Span] = [], ink: StyledInk) -> AttributedString {
        var text = AttributedString(body)
        var taken: [Range<String.Index>] = []
        for span in Self.spans(spans, in: body) {
            guard let marked = Range<AttributedString.Index>(span.range, in: text) else { continue }
            taken.append(span.range)
            text[marked].mergeAttributes(attributes(span.mark, ink: ink))
        }
        let mentions = mentions.prefix(maxMentions)
        for (mention, range) in zip(mentions, ranges(of: mentions, in: body)) {
            guard let range, !taken.contains(where: { $0.overlaps(range) }),
                  let marked = Range<AttributedString.Index>(range, in: text)
            else { continue }
            taken.append(range)
            text[marked].foregroundColor = ink.mention
            text[marked].inlinePresentationIntent = .stronglyEmphasized
            text[marked].link = mentionURL(mention)
        }
        for address in addresses(in: body) where !taken.contains(where: { $0.overlaps(address.range) }) {
            guard let marked = Range<AttributedString.Index>(address.range, in: text) else { continue }
            text[marked].link = address.url
            text[marked].foregroundColor = ink.mention
            if ink.underlinesLinks { text[marked].underlineStyle = .single }
        }
        return text
    }

    /// `RoomMentions.range` of each mention, the text walked once
    private static func ranges(of mentions: ArraySlice<TackyTypes.Mention>, in text: String) -> [Range<String.Index>?] {
        guard !mentions.isEmpty else { return [] }
        let places = Array(text.unicodeScalars.indices) + [text.endIndex]
        return mentions.map { mention in
            guard mention.begin >= 0, mention.end > mention.begin, mention.end < places.count,
                  let low = places[mention.begin].samePosition(in: text), let high = places[mention.end].samePosition(in: text)
            else { return nil }
            return low ..< high
        }
    }

    /// The words a search matched, behind them the highlight and over it black
    /// (`ranges` in code points of `body`).
    static func marked(_ text: AttributedString, body: String, ranges: [Range<Int>]) -> AttributedString {
        var text = text
        for range in ranges {
            guard let found = RoomMentions.range(begin: range.lowerBound, end: range.upperBound, in: body),
                  let marked = Range<AttributedString.Index>(found, in: text)
            else { continue }
            text[marked].backgroundColor = SharedStyle.Colors.Chat.searchMatch
            text[marked].foregroundColor = .black
        }
        return text
    }

    // MARK: Addresses

    struct Address: Equatable {
        let range: Range<String.Index>
        let url: URL
    }

    /// The addresses in `text`, in order.
    ///
    /// A bubble works its words out whenever its row is made again (a
    /// scroll, a redraw of the list), and the detector is the costliest
    /// part of that: what it found is kept per text (`found`), as UTF-16
    /// ranges, which mean the same in any copy of the same text.
    static func addresses(in text: String) -> [Address] {
        guard detector != nil, text.contains(where: { $0 == "." || $0 == ":" }) else { return [] }
        let key = text as NSString
        let hits: [Found]
        if let cached = found.object(forKey: key) {
            hits = cached.hits
        } else {
            hits = detect(text)
            found.setObject(FoundBox(hits), forKey: key)
        }
        return hits.compactMap { hit in
            Range(hit.range, in: text).map { Address(range: $0, url: hit.url) }
        }
    }

    private struct Found {
        let range: NSRange
        let url: URL
    }

    private final class FoundBox {
        let hits: [Found]
        init(_ hits: [Found]) { self.hits = hits }
    }

    /// Texts already looked through, the newest few hundred (NSCache is thread-safe).
    private nonisolated(unsafe) static let found: NSCache<NSString, FoundBox> = {
        let cache = NSCache<NSString, FoundBox>()
        cache.countLimit = 512
        return cache
    }()

    private static func detect(_ text: String) -> [Found] {
        guard let detector else { return [] }
        let whole = NSRange(text.startIndex..., in: text)
        return detector.matches(in: text, range: whole).compactMap { match in
            guard let found = Range(match.range, in: text), let url = match.url else { return nil }
            let range = trimmed(found, in: text)
            guard accepts(text[range], url: url) else { return nil }
            return Found(range: NSRange(range, in: text), url: range == found ? url : URL(string: String(text[range])) ?? url)
        }
    }

    /// The addresses as character offsets of `text`, for a line kept as characters.
    static func addressOffsets(in text: String) -> [(range: Range<Int>, url: URL)] {
        var index = text.startIndex
        var low = 0
        return addresses(in: text).map { address in
            low += text.distance(from: index, to: address.range.lowerBound)
            index = address.range.lowerBound
            return (low ..< low + text[address.range].count, address.url)
        }
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    private static let schemes: Set = ["http", "https", "mailto", "xmpp"]

    /// Last labels that are also words, fields or file extensions
    /// (`what.is`, `user.id`, `main.rs`): a two-label host ending in one
    /// needs a path to be taken (anotherim-js `AMBIGUOUS_TLDS`, `FILE_EXTENSIONS`).
    private static let doubtful: Set = [
        "id", "info", "is", "it", "at", "to", "do", "so", "no", "am", "pm", "in", "me", "be", "us", "my", "as", "by",
        "rs", "cc", "pl", "mo", "ac", "pt", "tf", "gd", "ml", "ai", "md", "py", "sh", "ps",
        "app", "page", "dev", "store", "shop", "site", "website", "online", "blog", "cloud", "news", "tech", "club",
        "pro", "cat", "moe", "wiki", "social", "digital", "agency", "studio", "design", "guru"
    ]

    /// Two-label hosts everybody writes without a scheme (anotherim-js `WELL_KNOWN`).
    private static let wellKnown: Set = ["t.me", "youtu.be", "notion.so", "docs.rs", "vk.com", "go.dev", "mastodon.social"]

    private static func accepts(_ found: Substring, url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), schemes.contains(scheme) else { return false }
        let written = found.lowercased()
        // an address with its scheme as written, or www.
        if written.hasPrefix(scheme + ":") || written.hasPrefix("www.") { return true }
        // a bare user@host is a jid as often as a mail address
        guard scheme == "http" || scheme == "https", found.allSatisfy(\.isASCII) else { return false }
        let host = written.prefix { $0 != "/" && $0 != ":" && $0 != "?" && $0 != "#" }
        let labels = host.split(separator: ".")
        guard labels.count == 2, host.count == written.count, let last = labels.last else { return true }
        return !doubtful.contains(String(last)) || wellKnown.contains(String(host))
    }

    /// Trailing sentence punctuation and a closing bracket the address did
    /// not open, given back to the sentence.
    private static func trimmed(_ range: Range<String.Index>, in text: String) -> Range<String.Index> {
        var end = range.upperBound
        var brackets: [Character: Int] = [:]
        for character in text[range] where "()[]".contains(character) {
            brackets[character, default: 0] += 1
        }
        while end > range.lowerBound {
            let last = text[text.index(before: end)]
            let opened: Character? = last == ")" ? "(" : last == "]" ? "[" : nil
            if let opened, brackets[opened, default: 0] < brackets[last, default: 0] {
                brackets[last, default: 0] -= 1
                end = text.index(before: end)
            } else if ".,:;!?'\"’”»…".contains(last) {
                end = text.index(before: end)
            } else {
                break
            }
        }
        return range.lowerBound ..< end
    }
}
