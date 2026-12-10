import SwiftUI

/// A chat row lifted for its menu: the row and where it stood in the window.
struct ChatListRowMenuTarget: Equatable {
    let item: ChatListItem
    let frame: CGRect
}

/// Where each shown row stands in the window, kept as the rows move and read only when one is held, so a
/// scroll draws nothing again.
final class ChatListRowFrames {
    private var frames: [String: CGRect] = [:]

    subscript(id: String) -> CGRect? {
        get { frames[id] }
        set { frames[id] = newValue }
    }
}

/// The own menu on a held chat row (style guide 4в8, owner's decision 6): the row lifted where it stood over the
/// dimmed list, rounded, the menu under it (over it when there is no room). A right click on the Mac keeps the
/// system's menu with the same lines.
struct ChatListRowMenuOverlay: View {
    let target: ChatListRowMenuTarget
    let model: ChatListRowModel
    let avatars: AvatarService
    let onAction: (ChatListRowAction) -> Void
    let onDismiss: () -> Void

    var body: some View {
        let row = ChatListRow(avatars: avatars, model: model, onAction: onAction)
        GeometryReader { geometry in
            let origin = geometry.frame(in: .global).origin
            KitLiftOverlay(
                source: target.frame.offsetBy(dx: -origin.x, dy: -origin.y),
                entries: entries(row),
                onDismiss: onDismiss
            ) {
                row
                    .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
    }

    private func entries(_ row: ChatListRow) -> [KitMenuEntry] {
        guard let status = RoomPresentation.rowStatusLine(target.item.entry) else { return row.menuEntries }
        return [.custom("status", AnyView(KitMenuNote(text: status))), .separator("status")] + row.menuEntries
    }
}
