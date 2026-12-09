import SwiftUI

/// The acts the chat's later features add to its menus.
extension ChatScreen {
    /// "Clear history…" (style guide 4в20): a line of its own between rules, not red; red is only the question's
    @ViewBuilder
    var clearHistoryItem: some View {
        if viewModel.canClearHistory {
            Divider()
            Button(ClearHistory.menuTitle, systemImage: "eraser", action: confirmClearHistory)
        }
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
