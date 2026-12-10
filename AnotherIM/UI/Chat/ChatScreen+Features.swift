import SwiftUI

/// The acts the chat's later features add to its menus.
extension ChatScreen {
    /// "Clear history…" (style guide 4в20): a line of its own between rules, not red; red is only the question's
    var clearHistoryItem: [KitMenuEntry] {
        guard viewModel.canClearHistory else { return [] }
        return [.separator("clear"), .item(KitMenuItem(id: "clear", title: ClearHistory.menuTitle, systemImage: "eraser", action: confirmClearHistory))]
    }

    func confirmClearHistory() {
        router.showAlert(.alert, title: ClearHistory.question, subtitle: ClearHistory.message(keeps: viewModel.keepsClearedHistory)) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive) {
                Task { await viewModel.clearHistory() }
            } label: {
                Text(ClearHistory.confirm)
            }
        }
    }
}
