import SwiftUI

/// A chat row lifted for its menu: the row and where it stood in the window.
struct ChatListRowMenuTarget: Equatable {
    let item: ChatListItem
    let frame: CGRect
}

/// The own menu on a held chat row (style guide 4в8, owner's decision 6): the row lifted where it stood over the
/// dimmed window, rounded, over the floating bar too, the menu under it (over it when there is no room); a room's state
/// first. A right click on the Mac keeps the system's menu with the same lines.
struct ChatListRowMenuOverlay: View {
    let target: ChatListRowMenuTarget
    let model: ChatListRowModel
    let avatars: AvatarService
    let onAction: (ChatListRowAction) -> Void
    let onDismiss: () -> Void

    @State private var place = KitWindowFrame()
    @State private var cover = KitMenuCover()

    var body: some View {
        KitWindowFrameProbe(frame: place)
            .allowsHitTesting(false)
            .onAppear(perform: open)
            .onDisappear { cover.close() }
    }

    private func open() {
        let row = ChatListRow(avatars: avatars, model: model, onAction: onAction)
        var picked: (() -> Void)?
        let lines = entries(row).map { $0.deferred { picked = $0 } }
        let cover = cover
        let menu = KitLiftOverlay(source: target.frame, keepsLowSource: true, entries: lines, onDismiss: {
            cover.close()
            onDismiss()
        }, lifted: {
            row
                .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        })
        cover.open(menu, environment: place.environment, in: place.window) {
            KitMenuButton<EmptyView>.run(picked)
        }
    }

    private func entries(_ row: ChatListRow) -> [KitMenuEntry] {
        guard let status = RoomPresentation.rowStatusLine(target.item.entry) else { return row.menuEntries }
        return [.note("status", status), .separator("status")] + row.menuEntries
    }
}
