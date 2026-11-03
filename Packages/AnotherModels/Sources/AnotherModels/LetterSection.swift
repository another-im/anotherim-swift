import Foundation

/// A list's names under their first letter, as a contacts list with an
/// index has them: letters in order, accents folded, everything else under
/// "#" at the end.
public struct LetterSection<Item: Hashable & Sendable>: Identifiable, Hashable, Sendable {
    public var id: String { letter }
    public let letter: String
    public let items: [Item]

    public static func sections(_ items: [Item], name: (Item) -> String) -> [LetterSection] {
        let named = items.map { (item: $0, name: name($0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        var order: [String] = []
        var groups: [String: [Item]] = [:]
        for entry in named {
            let letter = Self.letter(of: entry.name)
            if groups[letter] == nil { order.append(letter) }
            groups[letter, default: []].append(entry.item)
        }
        order.sort { lhs, rhs in
            if (lhs == "#") != (rhs == "#") { return rhs == "#" }
            return lhs.localizedStandardCompare(rhs) == .orderedAscending
        }
        return order.map { LetterSection(letter: $0, items: groups[$0] ?? []) }
    }

    static func letter(of name: String) -> String {
        guard let first = name.trimmingCharacters(in: .whitespaces).first, first.isLetter else { return "#" }
        // Å and É under A and E, as the system's contacts have them.
        return String(first).folding(options: .diacriticInsensitive, locale: nil).uppercased()
    }
}
