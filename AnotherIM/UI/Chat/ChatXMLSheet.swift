import SwiftUI

/// "View XML" (style guide 4в19): the stanza libtacky stored for one message, one element a line in the code
/// type, under the sheet's bar with the cross at the leading edge and Copy at the trailing one.
struct ChatXMLSheet: View {
    let load: () async throws -> String

    /// nil while the read is out
    @State private var xml: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(SharedStyle.Colors.Background.light.ignoresSafeArea())
            .kitSheetBar(String(localized: "Chat.xml.title", defaultValue: "Message XML"), close: { dismiss() }, trailing: { copyButton })
            .task {
                xml = MessageXML.formatted((try? await load()) ?? "")
            }
    }

    @ViewBuilder private var copyButton: some View {
        if let xml, !xml.isEmpty {
            KitBarButton(systemImage: "document.on.document", label: String(localized: .chatMessageActionsCopy)) {
                UIPasteboard.general.setPrivateString(xml)
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let xml {
            if xml.isEmpty {
                KitEmptyState(
                    title: String(localized: "Chat.xml.empty", defaultValue: "No stanza recorded for this message"),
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
                            .foregroundStyle(SharedStyle.Colors.Text.main)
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
}
