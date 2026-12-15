import SwiftUI

/// A XEP-0382 spoiler before the reader asks for it: in place of the words and the files, the sender's hint and
/// a tap that shows them.
struct ChatSpoilerCover: View {
    let hint: String
    let ink: Color
    let onShow: () -> Void

    var body: some View {
        Button(action: onShow) {
            HStack(alignment: .center, spacing: SharedStyle.Space.x8) {
                Image(systemName: "eye.slash")
                    .font(SharedStyle.Fonts.messageText)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(ChatMessagePreview.spoilerWord(hint))
                        .font(SharedStyle.Fonts.messageText)
                        .multilineTextAlignment(.leading)
                    Text(Self.showWord)
                        .font(SharedStyle.Fonts.messageMeta)
                        .opacity(0.7)
                }
            }
            .foregroundStyle(ink)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("chat.spoiler.show")
    }

    /// A click on the Mac, a tap elsewhere.
    static var showWord: String {
        ProcessInfo.processInfo.isMacCatalystApp
            ? String(localized: "Chat.spoiler.showMac", defaultValue: "Click to show")
            : String(localized: "Chat.spoiler.show", defaultValue: "Tap to show")
    }
}
