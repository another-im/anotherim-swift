import SwiftUI

/// "View XML": the stanza libtacky stored for one message (`message raw_xml`), one element a line, with
/// Copy (anotherim-js `sheets/message-xml.ts`)
struct MessageXMLSheet: View {
    let load: () async throws -> String

    /// `nil` while the read is out
    @State private var xml: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kitSheetBar(String(localized: "Chat.xml.title", defaultValue: "Message XML"), close: { dismiss() }, trailing: {
                if let xml, !xml.isEmpty {
                    KitBarButton(systemImage: "document.on.document", label: String(localized: .chatMessageActionsCopy)) {
                        UIPasteboard.general.string = xml
                    }
                }
            })
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .task {
                xml = Self.formatted((try? await load()) ?? "")
            }
    }

    @ViewBuilder
    private var content: some View {
        if let xml {
            if xml.isEmpty {
                ContentUnavailableView(
                    String(localized: "Chat.xml.empty", defaultValue: "No stanza recorded for this message"),
                    systemImage: "chevron.left.forwardslash.chevron.right"
                )
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
                        Text(String(localized: "Chat.xml.note", defaultValue: "The record kept on this device, not what went over the network"))
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        Text(verbatim: xml)
                            .font(SharedStyle.Fonts.messageCode)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(SharedStyle.Space.x16)
                }
            }
        } else {
            ProgressView()
        }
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
