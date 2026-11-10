import Combine

/// One chat screen's hold on its chat, kept with the screen's state.
///
/// SwiftUI says `onDisappear` both when a page is pushed over the screen
/// (the contact's, the members, the encryption's) and when the screen is
/// popped; only the screen's state going says the second. A covered screen
/// keeps the chat open and stops reading it (`ChatViewModel.cover`), the
/// way back shows it as it was (`show`); the chat closes (`stop`) when the
/// state goes. web keeps its open chat the same way while a page is over
/// it (store.ts, the open chat not re-read).
@MainActor
final class ChatScreenHold: ObservableObject {
    let chat: ChatViewModel
    private var started = false
    private var shown = false

    init(chat: ChatViewModel) {
        self.chat = chat
    }

    deinit {
        guard started else { return }
        Task { @MainActor [chat, shown] in
            if shown { chat.cover() }
            chat.stop()
        }
    }

    /// The screen came on top: opened the first time, shown again after.
    /// Counted at once, opened after: a `disappeared` while it opens finds
    /// the screen counted.
    func appeared() {
        guard !shown else { return }
        shown = true
        if started {
            chat.show()
        } else {
            started = true
            chat.attach()
            Task { [chat] in await chat.openIfNeeded() }
        }
    }

    /// The screen was covered, or is going.
    func disappeared() {
        guard shown else { return }
        shown = false
        chat.cover()
    }
}
