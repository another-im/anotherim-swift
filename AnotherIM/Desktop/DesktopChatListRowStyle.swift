import SwiftUI

extension ChatListRowStyle {
    /// anotherim-js's row (chat-row-styles.ts): 6px over and under, the
    /// `--list-gutter` 12px at the edges and after the avatar, 2px between
    /// the lines, the preview in the small type; no hairline between rows
    /// (the padding and the hover keep them apart) and no padlock (the
    /// chat's header says it).
    static let desktop = ChatListRowStyle(
        avatarGap: SharedStyle.Platform.web(12),
        lineSpacing: SharedStyle.Platform.web(2),
        horizontalPadding: SharedStyle.Platform.web(12),
        verticalPadding: SharedStyle.Platform.web(6),
        previewFont: SharedStyle.Fonts.body3,
        separators: false,
        hoverTint: true,
        showsPadlock: false
    )
}
