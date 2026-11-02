import Foundation

/// XEP-0372 mentions in a room (GROUPCHATS-SPEC.md §3.5): what goes out with
/// `message send`. Offsets on the wire are Unicode code points (`String.unicodeScalars`),
/// never UTF-16 units or grapheme clusters: an emoji or a flag before a nick
/// moves them differently in each.
enum RoomMentions {
    // MARK: Offsets

    /// A range of `text` as code-point offsets.
    static func codePoints(of range: Range<String.Index>, in text: String) -> (begin: Int, end: Int) {
        let scalars = text.unicodeScalars
        let begin = scalars.distance(from: scalars.startIndex, to: range.lowerBound.samePosition(in: scalars) ?? range.lowerBound)
        let end = scalars.distance(from: scalars.startIndex, to: range.upperBound.samePosition(in: scalars) ?? range.upperBound)
        return (begin, end)
    }

    // MARK: Sending

    /// The text XML can carry, as libtacky's `XmlText` makes a body before
    /// it checks the mentions: C0 controls but tab and newlines, and the
    /// non-characters U+FFFE/U+FFFF, removed. Offsets are counted on this.
    static func xmlSafe(_ text: String) -> String {
        let scalars = text.unicodeScalars.filter { scalar in
            let value = scalar.value
            if value < 0x20 { return value == 0x09 || value == 0x0A || value == 0x0D }
            return value != 0xFFFE && value != 0xFFFF
        }
        return String(String.UnicodeScalarView(scalars))
    }

    /// The `xmpp:` URI of an occupant: `xmpp:room@service/nick`, the nick
    /// percent-encoded as RFC 5122 asks of a resource.
    static func uri(room: String, nick: String) -> String {
        "xmpp:\(RoomAddress.room(room))/\(nick.addingPercentEncoding(withAllowedCharacters: resourceAllowed) ?? nick)"
    }

    private static let resourceAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~!$'()*+,:@")
        return set
    }()

    /// Every `@nick` in `body` naming one of `nicks`, at the start of a word
    /// and ending at one; the longest nick wins where several match
    /// ("@Anna Smith" over "@Anna"). The range covers the nick, not the `@`.
    static func mentions(in body: String, room: String, nicks: [String]) -> [TackyTypes.Mention] {
        let candidates = Array(Set(nicks.filter { !$0.isEmpty })).sorted { $0.count > $1.count }
        guard !candidates.isEmpty else { return [] }
        var found: [TackyTypes.Mention] = []
        var index = body.startIndex
        while index < body.endIndex, let at = body[index...].firstIndex(of: "@") {
            let afterAt = body.index(after: at)
            let rest = body[afterAt...]
            let restCount = rest.count
            let nick = isWordStart(at, in: body) ? candidates.first { candidate in
                guard restCount >= candidate.count else { return false }
                return rest.prefix(candidate.count).compare(candidate, options: .caseInsensitive) == .orderedSame
                    && endsWord(rest, length: candidate.count)
            } : nil
            guard let nick else {
                index = afterAt
                continue
            }
            let end = body.index(afterAt, offsetBy: nick.count)
            let offsets = codePoints(of: afterAt ..< end, in: body)
            found.append(TackyTypes.Mention(begin: offsets.begin, end: offsets.end, uri: uri(room: room, nick: nick)))
            index = end
        }
        return found
    }

    private static func isWordStart(_ at: String.Index, in text: String) -> Bool {
        guard at > text.startIndex else { return true }
        let before = text[text.index(before: at)]
        return before.isWhitespace || "([{\"'«“‘<".contains(before)
    }

    private static func endsWord(_ rest: Substring, length: Int) -> Bool {
        guard rest.count > length else { return true }
        let next = rest[rest.index(rest.startIndex, offsetBy: length)]
        return !(next.isLetter || next.isNumber || next == "_")
    }

    // MARK: Words

    static func containsWord(_ word: String, in text: String) -> Bool {
        var search = text.startIndex ..< text.endIndex
        while let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: search) {
            let startOK = found.lowerBound == text.startIndex || !isWordCharacter(text[text.index(before: found.lowerBound)])
            let endOK = found.upperBound == text.endIndex || !isWordCharacter(text[found.upperBound])
            if startOK, endOK { return true }
            search = text.index(after: found.lowerBound) ..< text.endIndex
        }
        return false
    }

    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
