import Foundation

/// Someone the `@` autocomplete can offer: an occupant, or a member who is out.
struct MentionCandidate: Equatable, Sendable, Identifiable {
    let nick: String
    /// The real bare JID, when the room shows it.
    let jid: String
    let rank: RoomRank
    let isPresent: Bool

    var id: String { nick }
}

/// XEP-0372 mentions in a room (GROUPCHATS-SPEC.md §3.5): what goes out with
/// `message send`, what the composer offers after `@`, and what a bubble
/// tints. Offsets on the wire are Unicode code points (`String.unicodeScalars`),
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

    /// Code-point offsets back as a range of `text`; `nil` when they fall
    /// outside it, are reversed or empty, or split a character.
    static func range(begin: Int, end: Int, in text: String) -> Range<String.Index>? {
        let scalars = text.unicodeScalars
        guard begin >= 0, end > begin, end <= scalars.count else { return nil }
        let lower = scalars.index(scalars.startIndex, offsetBy: begin)
        let upper = scalars.index(scalars.startIndex, offsetBy: end)
        guard let low = lower.samePosition(in: text), let high = upper.samePosition(in: text) else { return nil }
        return low ..< high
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

    /// The `xmpp:` URI of an occupant, `xmpp:room@service/nick`, the nick as
    /// it is: libtacky takes a mention's uri unencoded and writes the
    /// RFC 5122 form itself (message.tcl `MentionUriWire`, since 1.2.0), so
    /// one encoded here named nobody for a nick with a space in it.
    static func uri(room: String, nick: String) -> String {
        "xmpp:\(RoomAddress.room(room))/\(nick)"
    }

    /// The nick an `xmpp:room@service/nick` URI names, when it is about `room`.
    static func nick(fromURI uri: String, room: String) -> String? {
        guard uri.lowercased().hasPrefix("xmpp:") else { return nil }
        let rest = String(uri.dropFirst("xmpp:".count))
        guard RoomAddress.room(rest) == RoomAddress.room(room), let nick = RoomAddress.nick(ofOccupant: rest) else { return nil }
        return nick
    }

    /// The word that names the whole room: what the picker's "Everyone" types
    /// (anotherim-js state/mentions.ts `EVERYONE_TOKEN`).
    static let everyoneToken = "all"

    /// Whether the picker still offers "Everyone" for `query`: `all`, or the
    /// entry's label, starting with it (anotherim-js `everyoneMatches`).
    static func everyoneMatches(_ query: String, label: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty || everyoneToken.hasPrefix(needle) || label.lowercased().hasPrefix(needle)
    }

    /// Every `@nick` in `body` naming one of `nicks`, at the start of a word
    /// and ending at one, never inside code or an address; the longest nick
    /// wins where several match ("@Anna Smith" over "@Anna"). The range
    /// covers the nick, not the `@`. Of nicks of one length the one written
    /// case and all, else the only one written in another case: two that
    /// differ only in case name nobody (anotherim-js state/mentions.ts
    /// `typedAt`). With `everyone`, an `@all` naming nobody of `nicks` is the
    /// whole room (XEP-0513 `everyone`, the room's own URI). A nick of
    /// `absent` is named by the address there, not as `room/nick`, which
    /// would be nobody, or whoever takes the nick later.
    static func mentions(
        in body: String,
        room: String,
        nicks: [String],
        everyone: Bool = false,
        absent: [String: String] = [:]
    ) -> [TackyTypes.Mention] {
        mentions(in: body, room: room, nicks: Nicks(nicks, everyone: everyone), absent: absent)
    }

    /// The nicks `mentions` looks for, sorted once: every bubble of a room asks.
    struct Nicks: Equatable, Sendable {
        let longestFirst: [String]
        let allIsEveryone: Bool

        init(_ nicks: [String], everyone: Bool = false) {
            var named = Set(nicks.filter { !$0.isEmpty })
            // A nick of the room's own named "all" is that person.
            allIsEveryone = everyone && !named.contains { $0.compare(everyoneToken, options: .caseInsensitive) == .orderedSame }
            if allIsEveryone { named.insert(everyoneToken) }
            longestFirst = named.sorted { $0.count > $1.count }
        }
    }

    static func mentions(in body: String, room: String, nicks: Nicks, absent: [String: String] = [:]) -> [TackyTypes.Mention] {
        let allIsEveryone = nicks.allIsEveryone
        let candidates = nicks.longestFirst
        guard !candidates.isEmpty, body.contains("@") else { return [] }
        let closed = apart(closedRanges(in: body))
        var nextClosed = 0
        var looked = 0
        var counted = (index: body.startIndex, scalars: 0)
        var found: [TackyTypes.Mention] = []
        var index = body.startIndex
        while index < body.endIndex, looked < maxAts, let at = body[index...].firstIndex(of: "@") {
            let afterAt = body.index(after: at)
            while nextClosed < closed.count, closed[nextClosed].upperBound <= at { nextClosed += 1 }
            let open = isWordStart(at, in: body) && !(nextClosed < closed.count && closed[nextClosed].contains(at))
            if open { looked += 1 }
            guard open, let nick = written(body[afterAt...], of: candidates) else {
                index = afterAt
                continue
            }
            let end = body.index(afterAt, offsetBy: nick.count)
            let begin = counted.scalars + body.unicodeScalars.distance(from: counted.index, to: afterAt)
            let offsets = (begin: begin, end: begin + body.unicodeScalars.distance(from: afterAt, to: end))
            counted = (end, offsets.end)
            if allIsEveryone, nick == everyoneToken {
                found.append(TackyTypes.Mention(begin: offsets.begin, end: offsets.end, kind: .everyone, uri: "xmpp:\(RoomAddress.room(room))"))
            } else if let jid = absent[nick], !jid.isEmpty {
                found.append(TackyTypes.Mention(begin: offsets.begin, end: offsets.end, jid: jid, uri: "xmpp:\(jid)"))
            } else {
                found.append(TackyTypes.Mention(begin: offsets.begin, end: offsets.end, uri: uri(room: room, nick: nick)))
            }
            index = end
        }
        return found
    }

    /// the most `@` at a word start looked at in one body: the body is the sender's, a message names far fewer
    static let maxAts = 256

    /// the ranges sorted, the overlapping ones joined
    private static func apart(_ ranges: [Range<String.Index>]) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        for range in ranges.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = out.last, range.lowerBound <= last.upperBound {
                out[out.count - 1] = last.lowerBound ..< max(last.upperBound, range.upperBound)
            } else {
                out.append(range)
            }
        }
        return out
    }

    /// the nick `rest` opens with, of `candidates` longest first
    private static func written(_ rest: Substring, of candidates: [String]) -> String? {
        var start = 0
        while start < candidates.count {
            let length = candidates[start].count
            var end = start
            while end < candidates.count, candidates[end].count == length { end += 1 }
            defer { start = end }
            guard let typedEnd = rest.index(rest.startIndex, offsetBy: length, limitedBy: rest.endIndex),
                  endsWord(rest, at: typedEnd)
            else { continue }
            let typed = rest[..<typedEnd]
            let same = candidates[start ..< end]
            if let exact = same.first(where: { typed == $0 }) { return exact }
            let caseless = same.filter { typed.compare($0, options: .caseInsensitive) == .orderedSame }
            if caseless.count == 1 { return caseless[0] }
            if caseless.count > 1 { return nil }
        }
        return nil
    }

    /// Where an `@` names nobody: inside code (a fenced block, a span in
    /// backticks on one line) and inside an address.
    static func closedRanges(in body: String) -> [Range<String.Index>] {
        var out = BodyLinks.addresses(in: body).map(\.range)
        guard body.contains("`") else { return out }
        var fenceStart: String.Index?
        var line = body.startIndex
        while line < body.endIndex {
            let lineEnd = body[line...].firstIndex(where: \.isNewline) ?? body.endIndex
            let text = body[line ..< lineEnd]
            if text.hasPrefix("```") {
                if let start = fenceStart {
                    out.append(start ..< lineEnd)
                    fenceStart = nil
                } else {
                    fenceStart = line
                }
            } else if fenceStart == nil {
                var search = line
                while let open = body[search ..< lineEnd].firstIndex(of: "`") {
                    let inside = body.index(after: open)
                    guard let close = body[inside ..< lineEnd].firstIndex(of: "`") else { break }
                    out.append(open ..< body.index(after: close))
                    search = body.index(after: close)
                }
            }
            line = lineEnd < body.endIndex ? body.index(after: lineEnd) : lineEnd
        }
        // a fence never closed runs to the end
        if let start = fenceStart { out.append(start ..< body.endIndex) }
        return out
    }

    private static func isWordStart(_ at: String.Index, in text: String) -> Bool {
        guard at > text.startIndex else { return true }
        let before = text[text.index(before: at)]
        return before.isWhitespace || "([{\"'«“‘<".contains(before)
    }

    private static func endsWord(_ rest: Substring, at end: Substring.Index) -> Bool {
        guard end < rest.endIndex else { return true }
        let next = rest[end]
        return !(next.isLetter || next.isNumber || next == "_")
    }

    // MARK: The composer

    /// The `@…` being typed at the end of the composer: from the last `@` at
    /// a word start, on one line, at most 64 characters on.
    struct Query: Equatable, Sendable {
        /// Where the `@` is.
        let at: String.Index
        /// What follows it.
        let text: String
    }

    static func activeQuery(in text: String) -> Query? {
        guard let at = text.lastIndex(of: "@"), isWordStart(at, in: text) else { return nil }
        let typed = String(text[text.index(after: at)...])
        guard typed.count <= 64, !typed.contains(where: \.isNewline) else { return nil }
        // Two spaces in a row, or a trailing one after a finished word, end the query.
        guard !typed.contains("  "), !(typed.hasSuffix(" ") && typed.dropLast().contains(" ")) else { return nil }
        return Query(at: at, text: typed)
    }

    /// Who `query` could mean: nicks starting with it first (present before
    /// absent, then by rank and name), then nicks containing it; ourselves left out.
    static func suggestions(for query: String, candidates: [MentionCandidate], excluding myNick: String, limit: Int = 8) -> [MentionCandidate] {
        let needle = query.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        let pool = candidates.filter { !$0.nick.isEmpty && $0.nick != myNick }
        let folded = { (nick: String) in nick.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
        let order = { (lhs: MentionCandidate, rhs: MentionCandidate) -> Bool in
            if lhs.isPresent != rhs.isPresent { return lhs.isPresent }
            if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
            return lhs.nick.localizedCaseInsensitiveCompare(rhs.nick) == .orderedAscending
        }
        var seen = Set<String>()
        let unique = pool.filter { seen.insert($0.nick).inserted }
        guard !needle.isEmpty else { return Array(unique.sorted(by: order).prefix(limit)) }
        let prefix = unique.filter { folded($0.nick).hasPrefix(needle) }.sorted(by: order)
        let inside = unique.filter { !folded($0.nick).hasPrefix(needle) && folded($0.nick).contains(needle) }.sorted(by: order)
        return Array((prefix + inside).prefix(limit))
    }

    /// The composer with the query replaced by `@nick ` .
    static func complete(_ text: String, query: Query, nick: String) -> String {
        guard query.at >= text.startIndex, query.at < text.endIndex else { return text }
        return String(text[..<query.at]) + "@" + nick + " "
    }

    /// A backspace that bit into an `@nick` token takes the whole token: the
    /// composer's text after the edit, or `nil` when the edit was something
    /// else (a typed character, a paste, a deletion outside a mention).
    /// `nicks` is asked for only for a single deletion after an `@`: the
    /// room's candidates were built on every keystroke.
    static func collapsePartialMention(old: String, new: String, nicks: @autoclosure () -> [String]) -> String? {
        let before = Array(old)
        let after = Array(new)
        guard before.count == after.count + 1 else { return nil }
        var prefix = 0
        while prefix < after.count, before[prefix] == after[prefix] {
            prefix += 1
        }
        guard Array(before[(prefix + 1)...]) == Array(after[prefix...]) else { return nil }
        let removed = prefix
        guard before[..<removed].contains("@") else { return nil }
        for nick in Set(nicks().filter { !$0.isEmpty }) {
            let token = Array("@" + nick)
            var start = 0
            while start + token.count <= before.count {
                defer { start += 1 }
                guard Array(before[start ..< start + token.count]) == token else { continue }
                let end = start + token.count
                let wordStart = start == 0 || before[start - 1].isWhitespace || "([{\"'«“‘<".contains(before[start - 1])
                let wordEnd = end == before.count || !(before[end].isLetter || before[end].isNumber || before[end] == "_")
                guard wordStart, wordEnd, removed > start, removed < end else { continue }
                // Inside the nick (the `@` alone is an ordinary deletion): drop the token and one space after it.
                var tail = end
                if tail < before.count, before[tail] == " " { tail += 1 }
                return String(before[..<start]) + String(before[tail...])
            }
        }
        return nil
    }

    // MARK: Showing

    /// The ranges of `body` the mentions name; ones that do not fit the body are passed over.
    static func highlightRanges(in body: String, mentions: [TackyTypes.Mention]) -> [Range<String.Index>] {
        mentions.compactMap { range(begin: $0.begin, end: $0.end, in: body) }
            .sorted { $0.lowerBound < $1.lowerBound }
    }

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
