import AnotherModels
import Foundation

/// Addresses as people type them, read the way the old screens and
/// anotherim-js read them.
public enum Address {
    /// A person's bare address: trimmed and lowercased, an `xmpp:` link's
    /// query and a resource dropped; nil when it is not one.
    public static func person(_ text: String) -> String? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.lowercased().hasPrefix("xmpp:") {
            text = String(text.dropFirst("xmpp:".count))
            if let query = text.firstIndex(of: "?") { text = String(text[..<query]) }
            text = text.removingPercentEncoding ?? text
        }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        let parts = text.lowercased().split(separator: "@", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, isValidLocalpart(parts[0]), isValidDomain(parts[1]) else { return nil }
        return parts.joined(separator: "@")
    }

    /// A room named by `room@service`, `room@service?join` or
    /// `xmpp:room@service?join;password=secret`, percent-escapes undone; an
    /// `xmpp:` link with another action (`message`, `subscribe`) is no room.
    public static func room(_ text: String) -> (room: String, password: String?)? {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var password: String?
        if text.lowercased().hasPrefix("xmpp:") {
            text = String(text.dropFirst("xmpp:".count))
            if text.hasPrefix("//") {
                // RFC 5122's authority form (`xmpp://acc/room?join`): the account is not ours to pick.
                let rest = text.dropFirst(2)
                guard let slash = rest.firstIndex(of: "/") else { return nil }
                text = String(rest[rest.index(after: slash)...])
            }
            if let question = text.firstIndex(of: "?") {
                let parts = text[text.index(after: question)...].split(separator: ";").map(String.init)
                text = String(text[..<question])
                guard parts.first?.lowercased() == "join" else { return nil }
                for part in parts.dropFirst() {
                    let pair = part.split(separator: "=", maxSplits: 1).map(String.init)
                    if pair.count == 2, pair[0].lowercased() == "password" {
                        password = pair[1].removingPercentEncoding ?? pair[1]
                    }
                }
            }
            text = text.removingPercentEncoding ?? text
        } else if text.hasSuffix("?join") {
            text = String(text.dropLast("?join".count))
        }
        guard !text.contains("/"), let room = person(text) else { return nil }
        return (room, password?.isEmpty == true ? nil : password)
    }

    /// RFC 7622's localpart, as far as a name goes: not empty, no whitespace
    /// or `" & ' / : < > @`, at most 1023 bytes.
    public static func isValidLocalpart(_ localpart: String) -> Bool {
        guard !localpart.isEmpty, localpart.utf8.count <= 1023 else { return false }
        let forbidden = CharacterSet(charactersIn: "\"&'/:<>@").union(.whitespacesAndNewlines).union(.controlCharacters)
        return localpart.unicodeScalars.allSatisfy { !forbidden.contains($0) }
    }

    /// A domain: dotted labels of letters, digits and hyphens (any script),
    /// or a bracketed IPv6 literal.
    static func isValidDomain(_ domain: String) -> Bool {
        if domain.hasPrefix("["), domain.hasSuffix("]") { return domain.count > 2 }
        let labels = domain.split(separator: ".", omittingEmptySubsequences: false)
        return !domain.isEmpty && domain.utf8.count <= 1023 && labels.allSatisfy { label in
            !label.isEmpty && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || $0 == "-" }
        }
    }
}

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

extension Contact {
    /// The name a list shows: theirs, else their address.
    var shownName: String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? jid : name
    }

    func matches(_ query: String) -> Bool {
        query.isEmpty || shownName.localizedStandardContains(query) || jid.localizedStandardContains(query)
    }
}
