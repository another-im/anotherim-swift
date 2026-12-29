import Foundation

/// Words too long for one message, cut into numbered ones (anotherim-js state/long-message.ts).
enum LongMessage {
    /// one part at most, its number included
    static let partMax = 16 * 1024

    /// a text of more parts goes as a file only
    static let countMax = 10

    /// what a stanza carries besides the words, OMEMO's keys and envelope among them
    private static let allowance = 4096

    /// the server's limit as libtacky's refusal names it (tacky-core `check_sent`), the only place it is told
    static func limit(from error: String) -> Int? {
        guard let match = error.firstMatch(of: /over the (\d+) this stream's server accepts/) else { return nil }
        return Int(match.1)
    }

    /// how many bytes of words the server takes in one message, base64 allowed for
    static func room(under limit: Int?) -> Int {
        guard let limit else { return partMax }
        return max(1024, (limit - allowance) * 3 / 4)
    }

    static func partBytes(under limit: Int?) -> Int {
        min(partMax, room(under: limit))
    }

    /// the parts, each with " (2/5)" at its end: cut at a paragraph, else a line, a sentence, a word, else between two
    /// characters
    static func split(_ text: String, bytes: Int) -> [String] {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.utf8.count > bytes else { return words.isEmpty ? [] : [words] }
        // the number's own room grows with the count
        var digits = 1
        var pieces: [Substring]
        repeat {
            pieces = cut(words, room: max(1, bytes - (2 * digits + 4)))
            guard String(pieces.count).count > digits else { break }
            digits = String(pieces.count).count
        } while true
        return pieces.enumerated().map { "\($1) (\($0 + 1)/\(pieces.count))" }
    }

    private static func cut(_ words: String, room: Int) -> [Substring] {
        var pieces: [Substring] = []
        var start = words.startIndex
        while let first = words[start...].firstIndex(where: { !$0.isWhitespace }) {
            var end = first
            var taken = 0
            while end < words.endIndex {
                taken += words[end].utf8.count
                // one bigger than the room goes alone
                guard taken <= room || end == first else { break }
                end = words.index(after: end)
            }
            if end < words.endIndex, let better = lastBreak(in: words[first ..< end]) { end = better }
            let piece = words[first ..< end]
            pieces.append(piece[...(piece.lastIndex { !$0.isWhitespace } ?? first)])
            start = end
        }
        return pieces
    }

    private static let breaks = [#"\n[ \t]*\n\s*"#, #"\n\s*"#, #"[.!?…。！？][)"'»”’]*\s+"#, #"\s+"#].compactMap { try? NSRegularExpression(pattern: $0) }

    /// after the last of the best kind of break that lies in the second half
    private static func lastBreak(in window: Substring) -> String.Index? {
        let text = String(window)
        let whole = NSRange(text.startIndex..., in: text)
        for kind in breaks {
            guard let last = kind.matches(in: text, range: whole).last(where: { $0.range.location > 0 }) else { continue }
            let at = NSMaxRange(last.range)
            guard at * 2 > whole.length else { continue }
            // a break followed by a combining mark ends inside a character: the cut goes after it
            var end = text.startIndex
            var units = 0
            while units < at {
                units += text[end].utf16.count
                end = text.index(after: end)
            }
            return window.index(window.startIndex, offsetBy: text.distance(from: text.startIndex, to: end))
        }
        return nil
    }
}
