import SwiftUI
import UIKit

/// The message menu's reaction bar (anotherim-js chat-actions.ts
/// `reactionBar`): the quick six in one row at the menu's head, ours
/// marked, and a "+" that opens the picker for any other emoji; either way
/// the pick toggles that emoji in our set.
///
/// The row is the system's palette (`.controlGroupStyle(.palette)`, a
/// UIMenu shown as a palette): the one row of choices a context menu draws
/// on the phone and the iPad, and the one a Mac's menu draws (as the
/// Finder's tag colours), so the menu stays the system's own on each, with
/// its keys, its placement and its accessibility. A palette shows its
/// items' pictures, not their titles, so each emoji goes in as a picture
/// (`EmojiImage`); the title stays for VoiceOver.
struct ChatQuickReactions: View {
    /// The emoji we already reacted with.
    let mine: Set<String>
    let onReact: (String) -> Void
    let onMore: () -> Void

    var body: some View {
        ControlGroup {
            ForEach(ChatReactionCatalog.quick, id: \.self) { emoji in
                Toggle(isOn: Binding(get: { mine.contains(emoji) }, set: { _ in onReact(emoji) })) {
                    Label {
                        Text(emoji)
                    } icon: {
                        Image(uiImage: EmojiImage.image(emoji))
                            .renderingMode(.original)
                    }
                }
            }
            Button(action: onMore) {
                Label(String(localized: "Chat.reactions.add", defaultValue: "Add reaction"), systemImage: "plus")
            }
        }
        .controlGroupStyle(.palette)
        // the mac's app-wide switch style greys toggles out in a menu
        .toggleStyle(.automatic)
    }
}

/// An emoji drawn into a picture, for a palette that shows pictures only;
/// each drawn once.
@MainActor
enum EmojiImage {
    /// The emoji's size in points; a palette draws a picture at its own size.
    static let pointSize: CGFloat = 24

    private static var drawn: [String: UIImage] = [:]

    static func image(_ emoji: String) -> UIImage {
        if let image = drawn[emoji] { return image }
        let text = NSAttributedString(string: emoji, attributes: [.font: UIFont.systemFont(ofSize: pointSize)])
        let bounds = text.boundingRect(with: CGSize(width: 200, height: 200), options: [.usesLineFragmentOrigin], context: nil)
        let side = ceil(max(bounds.width, bounds.height))
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            text.draw(at: CGPoint(x: (side - bounds.width) / 2, y: (side - bounds.height) / 2))
        }
        .withRenderingMode(.alwaysOriginal)
        drawn[emoji] = image
        return image
    }
}
