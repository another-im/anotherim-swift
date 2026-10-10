import SwiftUI

extension ChatListRowStyle {
    /// Signal's row on a desk (the user, 2026-10-10, with Signal Desktop's
    /// screenshot: "For UI margins etc ... we are looking at Signal"): the
    /// row's highlight a rounded box kept 8px off the list's edges, grey
    /// under the open chat and fainter under the pointer, the avatar at
    /// Signal's proportion to the name, the last message on up to two lines
    /// in the small type; inside it anotherim-js's measures
    /// (chat-row-styles.ts: 6px over and under, 12px after the avatar, 2px
    /// between the lines), no hairline between rows and no padlock (the
    /// chat's header says it).
    static let desktop = ChatListRowStyle(
        avatarSize: .desktopRow,
        avatarGap: SharedStyle.Platform.web(12),
        lineSpacing: SharedStyle.Platform.web(2),
        horizontalPadding: SharedStyle.Platform.web(10),
        verticalPadding: SharedStyle.Platform.web(8),
        previewFont: SharedStyle.Fonts.body3,
        separators: false,
        hoverTint: true,
        showsPadlock: false,
        previewLines: 2,
        inset: SharedStyle.Platform.web(8),
        cornerRadius: SharedStyle.Platform.web(10),
        selectedTint: SharedStyle.Colors.Text.sub.opacity(0.16)
    )
}
