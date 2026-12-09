import SwiftUI
import UIKit

/// A message lifted for its menu: the row and where its bubble stood in the window.
struct ChatMenuTarget: Equatable {
    let container: ChatMessageContainerItem
    let frame: CGRect
}

/// The own message menu (style guide 4в8): the bubble lifted where it stood over a dimmed chat, the menu under
/// it (over it when there is no room), the reactions its first line.
struct ChatMessageMenuOverlay: View {
    let target: ChatMenuTarget
    let context: ChatRowContext
    let entries: [KitMenuEntry]
    let onDismiss: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            KitLiftOverlay(
                source: target.frame.offsetBy(dx: -origin.x, dy: -origin.y),
                trailing: ChatBubbleModel(target.container).isOwn,
                entries: entries,
                onDismiss: onDismiss
            ) {
                ChatBubble(model: ChatBubbleModel(target.container), context: context)
                    .allowsHitTesting(false)
            }
        }
        .ignoresSafeArea()
    }
}

/// The menu's first line: the quick reactions, ours marked, and "+" for the picker; a pick closes the menu.
struct ChatMenuReactions: View {
    let mine: Set<String>
    let onReact: (String) -> Void
    let onMore: () -> Void

    @Environment(\.kitMenuDismiss) private var dismiss

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ChatReactionCatalog.quick, id: \.self) { emoji in
                Button {
                    dismiss()
                    onReact(emoji)
                } label: {
                    Text(emoji)
                        .font(SharedStyle.Fonts.title2)
                        .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                        .background {
                            if mine.contains(emoji) {
                                Circle().fill(SharedStyle.Colors.Elements.active.opacity(0.18))
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(emoji)
                .accessibilityAddTraits(mine.contains(emoji) ? .isSelected : [])
            }
            Button {
                dismiss()
                onMore()
            } label: {
                Image(systemName: "plus")
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Chat.reactions.add", defaultValue: "Add reaction"))
        }
        .padding(.horizontal, SharedStyle.Space.x8)
    }
}

/// "N views" with a few readers' faces, our message's; a tap lists who read it.
struct ChatMenuViews: View {
    let readBy: ChatReadBy
    let picture: UIImage
    let action: () -> Void

    @Environment(\.kitMenuDismiss) private var dismiss

    var body: some View {
        Button {
            dismiss()
            action()
        } label: {
            HStack(spacing: SharedStyle.Space.x12) {
                Text(readBy.views)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(uiImage: picture)
                    .renderingMode(.original)
            }
            .padding(.horizontal, SharedStyle.Space.x20)
            .frame(minHeight: SharedStyle.Size.menuRow)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(readBy.title)
    }
}

/// A line of words the menu only shows: why a send failed.
struct ChatMenuNote: View {
    let text: String

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.footnote)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, SharedStyle.Space.x20)
            .padding(.vertical, SharedStyle.Space.x8)
    }
}
