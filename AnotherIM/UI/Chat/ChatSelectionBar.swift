import SwiftUI

/// Selection mode's bar in the composer's place, on the composer's own ground: Reply, Forward…, Copy and Delete,
/// each dimmed where not every picked message allows it, and Retry beside them for a lone failed send of ours. The
/// glyphs stand in one square each, so the words under them stay on one line.
struct ChatSelectionBar: View {
    let actions: ChatSelectionActions
    let onReply: () -> Void
    let onForward: () -> Void
    let onCopy: () -> Void
    let onDelete: () -> Void
    let onRetry: () -> Void

    @ScaledMetric(relativeTo: .title3) private var glyphSide = SharedStyle.Space.x24

    var body: some View {
        HStack(spacing: 0) {
            item(String(localized: .chatMessageActionsReply), "arrowshape.turn.up.left", actions.reply, "chat.selection.reply", onReply)
            item(String(localized: "Chat.message.actions.forward", defaultValue: "Forward…"), "arrowshape.turn.up.right", actions.forward, "chat.selection.forward", onForward)
            item(String(localized: .chatMessageActionsCopy), "document.on.document", actions.copy, "chat.selection.copy", onCopy)
            if actions.retry {
                item(String(localized: .chatMessageActionsRetry), "paperplane", true, "chat.selection.retry", onRetry)
            }
            item(String(localized: "Chat.message.actions.delete", defaultValue: "Delete"), "trash", actions.delete, "chat.selection.delete", onDelete, isDestructive: true)
        }
    }

    private func item(
        _ title: String,
        _ systemImage: String,
        _ enabled: Bool,
        _ identifier: String,
        _ action: @escaping () -> Void,
        isDestructive: Bool = false
    ) -> some View {
        Button(action: action) {
            VStack(spacing: SharedStyle.Space.x2) {
                Image(systemName: systemImage)
                    .font(SharedStyle.Fonts.glyph)
                    .frame(width: glyphSide, height: glyphSide)
                Text(title)
                    .font(SharedStyle.Fonts.caption2)
                    .lineLimit(1)
            }
            .foregroundStyle(isDestructive ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Elements.active)
            .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : SharedStyle.Dim.muted)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
    }
}
