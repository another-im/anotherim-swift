import Foundation

/// "View XML": the stanza libtacky stored for one message (`message raw_xml`), laid out one element a
/// line for a sheet with Copy (anotherim-js `sheets/message-xml.ts`). The record kept on this device,
/// not what went over the network.
enum MessageXML {
    static var title: String {
        String(localized: "Chat.xml.title", defaultValue: "Message XML")
    }

    static var empty: String {
        String(localized: "Chat.xml.empty", defaultValue: "No stanza recorded for this message")
    }

    static var note: String {
        String(localized: "Chat.xml.note", defaultValue: "The record kept on this device, not what went over the network")
    }

    /// the message menu's item
    static var menuItem: String {
        String(localized: "Chat.message.actions.viewXML", defaultValue: "View XML")
    }

    /// One element a line, two spaces a level, an element holding only text on its own line; anything not
    /// well formed comes back as it was (anotherim-js `formatXml`)
    static func formatted(_ stanza: String) -> String {
        guard !stanza.isEmpty, let pattern = try? NSRegularExpression(pattern: "<!--[\\s\\S]*?-->|<[^>]+>|[^<]+") else { return stanza }
        let source = stanza as NSString
        let tokens = pattern.matches(in: stanza, range: NSRange(location: 0, length: source.length)).map { source.substring(with: $0.range) }
        guard !tokens.isEmpty else { return stanza }
        var lines: [String] = []
        var depth = 0
        var index = 0
        func pad() -> String { String(repeating: "  ", count: depth) }
        while index < tokens.count {
            let token = tokens[index]
            index += 1
            if token.hasPrefix("<!--") || token.hasPrefix("<?") || token.hasSuffix("/>") {
                lines.append(pad() + token)
            } else if token.hasPrefix("</") {
                depth -= 1
                guard depth >= 0 else { return stanza }
                lines.append(pad() + token)
            } else if token.hasPrefix("<") {
                if index + 1 < tokens.count, !tokens[index].hasPrefix("<"), tokens[index + 1].hasPrefix("</") {
                    lines.append(pad() + token + tokens[index] + tokens[index + 1])
                    index += 2
                    continue
                }
                lines.append(pad() + token)
                depth += 1
            } else if !token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append(pad() + token.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return depth == 0 ? lines.joined(separator: "\n") : stanza
    }
}
