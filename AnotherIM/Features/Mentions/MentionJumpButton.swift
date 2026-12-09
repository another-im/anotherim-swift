import SwiftUI

/// The @ button over jump to latest: how many mentions of us wait past the
/// read point, a tap going to the oldest of them (`ChatMentions`).
struct MentionJumpButton: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "at")
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(width: 44, height: 44)
                .materialBackground(cornerRadius: SharedStyle.CornerRadius.big)
                .overlay(alignment: .top) {
                    SharedUnreadBadge(count: UInt64(count))
                        .alignmentGuide(.top) { $0[VerticalAlignment.center] }
                }
        }
        .accessibilityLabel(String(localized: "Chat.nextMention", defaultValue: "Next mention"))
        .accessibilityValue(String(count))
        .accessibilityIdentifier("chat.nextMention")
        .transition(.scale.combined(with: .opacity))
    }
}
