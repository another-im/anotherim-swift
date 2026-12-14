import Foundation

/// The reaction picker's emoji (ChatReactionPicker), as anotherim-js keeps
/// them (state/emoji.ts): Unicode's fully-qualified emoji by group, which
/// of them take a skin tone, and each one's CLDR name and keywords for the
/// search. The data is the web's own, generated there by
/// tools/emoji-data.mjs (Emoji 15.1, CLDR 44) and copied into
/// Resources/Emoji: `emoji.json` and the English words, the one language
/// the app speaks. Read once, the first time the picker opens.
struct EmojiCatalog: Sendable {
    struct Group: Sendable, Equatable {
        let key: String
        let emoji: [String]
    }

    let groups: [Group]
    /// The emoji a tone applies to.
    let tones: Set<String>
    /// The code points a tone modifier goes after (`toned`).
    let toneBases: Set<UInt32>
    /// The few whose toned forms the rule gets wrong, light to dark.
    let toneVariants: [String: [String]]
    /// Per emoji, `|name|keyword|...` lowercased.
    let words: [String: String]

    /// The five Fitzpatrick modifiers, light to dark; tone 0 is none (the yellow default).
    static let toneModifiers: [UInt32] = [0x1F3FB, 0x1F3FC, 0x1F3FD, 0x1F3FE, 0x1F3FF]

    /// The app's own, `nil` when the bundle has none to read.
    static let bundled: EmojiCatalog? = {
        guard let emoji = Bundle.main.url(forResource: "emoji", withExtension: "json"),
              let words = Bundle.main.url(forResource: "emoji-words-en", withExtension: "json"),
              let emojiData = try? Data(contentsOf: emoji),
              let wordsData = try? Data(contentsOf: words)
        else { return nil }
        return try? EmojiCatalog(emoji: emojiData, words: wordsData)
    }()

    private struct Raw: Decodable {
        struct RawGroup: Decodable {
            let key: String
            let emoji: [String]
        }
        let groups: [RawGroup]
        let tones: [String]
        let toneBases: [UInt32]
        let toneVariants: [String: [String]]
    }

    /// From the two files' bytes: `emoji.json`, and a words file mapping
    /// each emoji to its `|`-joined name and keywords.
    init(emoji: Data, words: Data) throws {
        let raw = try JSONDecoder().decode(Raw.self, from: emoji)
        let names = try JSONDecoder().decode([String: String].self, from: words)
        groups = raw.groups.map { Group(key: $0.key, emoji: $0.emoji) }
        tones = Set(raw.tones)
        toneBases = Set(raw.toneBases)
        toneVariants = raw.toneVariants
        var lowered: [String: String] = [:]
        for group in raw.groups {
            for emoji in group.emoji {
                if let line = names[emoji], !line.isEmpty {
                    lowered[emoji] = "|" + line.lowercased()
                }
            }
        }
        self.words = lowered
    }

    /// `emoji` in skin tone `tone` (1-5), or as it is when it takes none:
    /// the modifier after each code point that takes one, a VS16 after that
    /// code point dropped (U+261D U+FE0F toned is U+261D U+1F3FB), as
    /// emoji-test.txt lists every toned form.
    func toned(_ emoji: String, _ tone: Int) -> String {
        guard tone > 0, tones.contains(emoji) else { return emoji }
        if let listed = toneVariants[emoji] {
            return listed.indices.contains(tone - 1) ? listed[tone - 1] : emoji
        }
        guard Self.toneModifiers.indices.contains(tone - 1),
              let modifier = Unicode.Scalar(Self.toneModifiers[tone - 1])
        else { return emoji }
        let scalars = Array(emoji.unicodeScalars)
        var out = String.UnicodeScalarView()
        var index = 0
        while index < scalars.count {
            out.append(scalars[index])
            if toneBases.contains(scalars[index].value) {
                out.append(modifier)
                if index + 1 < scalars.count, scalars[index + 1].value == 0xFE0F { index += 1 }
            }
            index += 1
        }
        return String(out)
    }

    /// The emoji whose words match every word of `query`, each at the start
    /// of a word (`cat` finds a cat, not an education), those whose name
    /// begins with the query first; an emoji typed or pasted into the field
    /// finds itself.
    func search(_ query: String) -> [String] {
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return [] }
        let tokens = wanted.split(whereSeparator: \.isWhitespace).map(String.init)
        let bareQuery = Self.bare(wanted)
        var first: [String] = []
        var rest: [String] = []
        for group in groups {
            for emoji in group.emoji {
                if emoji == wanted || Self.bare(emoji) == bareQuery {
                    first.insert(emoji, at: 0)
                    continue
                }
                guard let line = words[emoji],
                      tokens.allSatisfy({ line.contains("|" + $0) || line.contains(" " + $0) })
                else { continue }
                if line.hasPrefix("|" + wanted) {
                    first.append(emoji)
                } else {
                    rest.append(emoji)
                }
            }
        }
        return first + rest
    }

    /// The emoji's name (the first of its words), for a tooltip and a
    /// screen reader; a toned one goes by its base's name.
    func name(of emoji: String) -> String {
        var line = words[emoji]
        if line == nil {
            let base = String(String.UnicodeScalarView(emoji.unicodeScalars.filter { !(0x1F3FB ... 0x1F3FF).contains($0.value) }))
            line = words[base] ?? words[base + "\u{FE0F}"]
        }
        guard let line else { return "" }
        return line.dropFirst().split(separator: "|", omittingEmptySubsequences: false).first.map(String.init) ?? ""
    }

    /// Without the emoji presentation selector, which one keyboard types and another leaves out.
    static func bare(_ text: String) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.filter { $0.value != 0xFE0F }))
    }
}

/// One part of the picker's grid: the search's matches, the clock's, or a group's.
struct EmojiSection: Equatable {
    enum Title: Equatable {
        case search
        case recent
        case group(String)

        /// the part's key: the search's, the clock's (`EmojiRules.recentTab`) or the group's
        var key: String {
            switch self {
            case .search: "search"
            case .recent: EmojiRules.recentTab
            case .group(let key): key
            }
        }
    }

    let title: Title
    let emoji: [String]
}

/// A line of the picker's grid: a part's heading, or up to a row's count of its emoji.
struct EmojiGridRow: Identifiable, Equatable {
    /// the part's key, a bar, the line's place in it: `people|0` the heading, `people|1` its first emoji
    let id: String
    let section: EmojiSection.Title
    /// none on a heading
    let emoji: [String]

    var isHeading: Bool {
        emoji.isEmpty
    }

    /// the part a line's id names
    static func sectionKey(of id: String) -> String {
        String(id.prefix { $0 != "|" })
    }
}

extension EmojiCatalog {
    /// The grid's parts, as Telegram's expanded reactions have them: the search's matches alone while `query` has
    /// words; else the clock's first, when there are any, then every group. A group's and a search's emoji in `tone`,
    /// the clock's as they were picked.
    func sections(query: String, recents: [String], tone: Int) -> [EmojiSection] {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [EmojiSection(title: .search, emoji: search(query).map { toned($0, tone) })]
        }
        let clock = recents.isEmpty ? [] : [EmojiSection(title: .recent, emoji: recents)]
        return clock + groups.map { EmojiSection(title: .group($0.key), emoji: $0.emoji.map { toned($0, tone) }) }
    }
}

extension EmojiRules {
    /// The grid's lines, `columns` emoji to a line so each column stands under one of the menu's quick reactions: a
    /// heading before each part, a part with no emoji (a search that found none) left out.
    static func rows(_ sections: [EmojiSection], columns: Int) -> [EmojiGridRow] {
        guard columns > 0 else { return [] }
        var rows: [EmojiGridRow] = []
        for section in sections where !section.emoji.isEmpty {
            let key = section.title.key
            rows.append(EmojiGridRow(id: key + "|0", section: section.title, emoji: []))
            for start in stride(from: 0, to: section.emoji.count, by: columns) {
                let line = Array(section.emoji[start ..< min(start + columns, section.emoji.count)])
                rows.append(EmojiGridRow(id: key + "|\(start / columns + 1)", section: section.title, emoji: line))
            }
        }
        return rows
    }
}
