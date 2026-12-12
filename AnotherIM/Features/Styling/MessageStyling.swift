import Foundation
import SwiftUI

/// XEP-0393 message styling, drawn from the tree libtacky sends as a row's
/// `styled` (another-tacky's `styling.tcl`): the parser runs once, in the
/// backend, and every client draws the same blocks and runs, so nothing
/// here reads the body for directives (anotherim-js views/styled.ts).
///
/// A run is a piece of one line with the spans over it: `*bold*`,
/// `_italic_`, `~strike~` and `` `mono` `` accumulate as the run's
/// presentation intents. A directive character is its own run with
/// `marker` set: the XEP recommends it stays visible (§8), so it is dimmed,
/// never dropped -- the text a reader selects and copies is the text that
/// was sent. A preformatted block is a frame with its language as a small
/// label, the fences not in its text; a quotation is a left rule with its
/// blocks drawn by the same rule, so quotes nest as deep as written.
enum MessageStyling {
    /// "Format text (bold, italic, code)" in Settings › Interface: draw the
    /// tree, or the body as written. libtacky's setting table holds it for
    /// the profile, as anotherim-js keeps it: on unless `0`, so a row nobody
    /// told anything draws what libtacky parsed.
    static let settingKey = "message_styling"
    /// libtacky's word as last read or written, which a bubble reads as it draws.
    static let defaultsKey = "MessageStyling"

    static func isOn(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: defaultsKey) as? Bool ?? true
    }

    static func keep(_ value: String, in defaults: UserDefaults = .standard) {
        defaults.set(value != "0", forKey: defaultsKey)
    }

    /// The row's tree, or nil where it has none (no directive in the text,
    /// or the sender's `<unstyled/>`). A reply's leading quote is its
    /// banner's, not its body's (`withoutQuoteBlocks`).
    static func blocks(of message: TackyMessage) -> [TackyTypes.StyledBlock]? {
        guard !message.retracted, !message.styled.arrayValue.isEmpty else { return nil }
        let blocks = [TackyTypes.StyledBlock](fromWire: message.styled)
        let isReply = message.replyToTimestamp > 0 || !message.replyID.isEmpty
        return isReply ? withoutQuoteBlocks(blocks) : blocks
    }

    /// A styled body's leading quote blocks, and an empty line after them,
    /// left out (anotherim-js `withoutQuoteBlocks`); a body that is nothing
    /// else is left whole.
    static func withoutQuoteBlocks(_ blocks: [TackyTypes.StyledBlock]) -> [TackyTypes.StyledBlock] {
        var index = 0
        while index < blocks.count, blocks[index].kind == "quote" {
            index += 1
        }
        guard index > 0 else { return blocks }
        if index < blocks.count, blocks[index].kind == "plain",
           !(blocks[index].runs ?? []).contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            index += 1
        }
        return index < blocks.count ? Array(blocks[index...]) : blocks
    }

    /// The text without the `>` lines at its very start, and the blank line
    /// after them: what a one-line preview reads (anotherim-js
    /// `withoutQuote`); a text that is nothing else is left as it is.
    static func withoutQuote(_ text: String) -> String {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false)[...]
        guard lines.first?.hasPrefix(">") == true else { return text }
        while let line = lines.first, line.hasPrefix(">") {
            lines = lines.dropFirst()
        }
        if lines.first?.isEmpty == true {
            lines = lines.dropFirst()
        }
        let rest = lines.joined(separator: "\n")
        return rest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? text : rest
    }

    /// The text without its fence lines (anotherim-js `withoutFences`): a
    /// line that is ``` (with a language word after it or not) opens or
    /// closes a frame in the bubble and says nothing in a one-line preview.
    /// The block's own lines stay; a text that is only fences is left.
    static func withoutFences(_ text: String) -> String {
        guard text.contains("```") else { return text }
        var out = ""
        var start = text.startIndex
        while start < text.endIndex {
            let newline = text[start...].firstIndex(of: "\n")
            let end = newline.map { text.index(after: $0) } ?? text.endIndex
            let line = text[start ..< (newline ?? text.endIndex)]
            if !line.drop(while: { $0 == " " || $0 == "\t" }).hasPrefix("```") {
                out += text[start ..< end]
            }
            start = end
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? text : out
    }
}

// MARK: - Mentions
extension MessageStyling {
    /// the most different mention words looked for in one line: the words and the line are the sender's
    static let maxMentionWords = 32
    /// the longest mention word looked for, in characters: a nick is at most 1023 bytes (rfc 7622), with its @
    static let maxMentionWordLength = 1024

    /// The words each mention covers in the body as sent, and whom they
    /// open: the tree has no offsets into the body (its fences and markers
    /// are not where the body has them), so a mention is found again by its words.
    static func mentionWords(_ body: String, mentions: [TackyTypes.Mention]) -> [StyledMention] {
        let scalars = Array(body.unicodeScalars)
        return mentions.prefix(BodyLinks.maxMentions).compactMap { mention in
            guard mention.begin >= 0, mention.begin < mention.end, mention.end <= scalars.count,
                  mention.end - mention.begin <= maxMentionWordLength
            else { return nil }
            var view = String.UnicodeScalarView()
            view.append(contentsOf: scalars[mention.begin ..< mention.end])
            return StyledMention(words: String(view), link: BodyLinks.mentionURL(mention))
        }
    }

    /// Where the mentions' words stand in a line's text (code and markers
    /// blanked), in characters: each place once, not inside a longer word,
    /// never over another (anotherim-js `mentionRangesIn`).
    static func mentionRanges(in characters: [Character], words: [String]) -> [Range<Int>] {
        mentionPlaces(in: characters, words: words).map(\.range)
    }

    /// `mentionRanges` with the index of the word found at each place, the
    /// first index of a word given more than once.
    static func mentionPlaces(in characters: [Character], words: [String]) -> [(range: Range<Int>, word: Int)] {
        var out: [(range: Range<Int>, word: Int)] = []
        // Each place taken by a mention so far: the overlap check in one
        // read, as the words and the line are both the sender's and a long
        // line of a short word found often is cheap to send.
        var taken = [Bool](repeating: false, count: characters.count)
        var looked = Set<String>()
        for (index, word) in words.enumerated() where looked.count < maxMentionWords {
            guard !word.isEmpty,
                  word.index(word.startIndex, offsetBy: min(characters.count, maxMentionWordLength), limitedBy: word.endIndex).map({ $0 == word.endIndex }) ?? true,
                  looked.insert(word).inserted
            else { continue }
            let needle = Array(word)
            var takenBefore = [Int](repeating: 0, count: characters.count + 1)
            for place in characters.indices {
                takenBefore[place + 1] = takenBefore[place] + (taken[place] ? 1 : 0)
            }
            var lastEnd = 0
            for end in matchEnds(of: needle, in: characters) {
                let start = end - needle.count
                if start < lastEnd || takenBefore[end] != takenBefore[start] { continue }
                if start > 0, isWordCharacter(characters[start - 1]) { continue }
                if end < characters.count, isWordCharacter(characters[end]) { continue }
                for place in start ..< end { taken[place] = true }
                lastEnd = end
                out.append((start ..< end, index))
            }
        }
        return out.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// where `needle` ends in `text`, overlaps included, in one walk (knuth-morris-pratt)
    private static func matchEnds(of needle: [Character], in text: [Character]) -> [Int] {
        var border = [Int](repeating: 0, count: needle.count)
        var length = 0
        for index in needle.indices.dropFirst() {
            while length > 0, needle[index] != needle[length] { length = border[length - 1] }
            if needle[index] == needle[length] { length += 1 }
            border[index] = length
        }
        var ends: [Int] = []
        length = 0
        for (index, character) in text.enumerated() {
            while length > 0, character != needle[length] { length = border[length - 1] }
            if character == needle[length] { length += 1 }
            if length == needle.count {
                ends.append(index + 1)
                length = border[length - 1]
            }
        }
        return ends
    }

    /// Whether a character carries a word on, so a mention's words that run into it are not the mention.
    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
            || character.unicodeScalars.contains { $0.properties.generalCategory == .nonspacingMark }
    }
}
