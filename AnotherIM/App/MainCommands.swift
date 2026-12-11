import SwiftUI

/// The menu bar's commands on the Mac (and an iPad's keyboard): Settings
/// (⌘,), New Chat (⌘N) and Search Chats (⌘F), as the main window has them
/// (⌘F searches the open chat instead from inside it, or where the list is
/// not on screen: `ChatSearchOpener`),
/// and the Window menu's Next Chat and Previous Chat (⌃Tab, ⌃⇧Tab), which
/// step through the list as Telegram for macOS and anotherim-js do.
/// The window says what each does (`focusedSceneValue`, `MainScreen`); with
/// no main window up -- the lock screen, the welcome card -- they are off.
struct MainCommands: Commands {
    @FocusedValue(\.mainActions) private var actions
    @FocusedValue(\.chatSearchOpener) private var chatSearch

    var body: some Commands {
        CommandGroup(replacing: .appSettings) {
            Button(String(localized: "Main.command.settings", defaultValue: "Settings…")) {
                actions?.showSettings()
            }
            .keyboardShortcut(",")
            .disabled(actions == nil)
        }
        // In the File menu with New Chat, not under Edit: a key is the first
        // menu item's that has it, and Edit's Find (UIKit's, for text views)
        // would take ⌘F there first.
        CommandGroup(replacing: .newItem) {
            Button(String(localized: "Main.command.newChat", defaultValue: "New Chat")) {
                actions?.newChat()
            }
            .keyboardShortcut("n")
            .disabled(actions == nil)

            Button(String(localized: "Main.command.search", defaultValue: "Search Chats")) {
                if let chatSearch { chatSearch.open() } else { actions?.searchChats() }
            }
            .keyboardShortcut("f")
            .disabled(actions == nil && chatSearch == nil)
        }
        // Off in a narrow window, whose list and chat are not side by side.
        CommandGroup(before: .windowArrangement) {
            Button(String(localized: "Main.command.nextChat", defaultValue: "Next Chat")) {
                actions?.stepChat?(1)
            }
            .keyboardShortcut(.tab, modifiers: .control)
            .disabled(actions?.stepChat == nil)

            Button(String(localized: "Main.command.previousChat", defaultValue: "Previous Chat")) {
                actions?.stepChat?(-1)
            }
            .keyboardShortcut(.tab, modifiers: [.control, .shift])
            .disabled(actions?.stepChat == nil)

            Divider()
        }
    }
}

/// What the main window does for `MainCommands`.
struct MainActions {
    let showSettings: @MainActor () -> Void
    let newChat: @MainActor () -> Void
    let searchChats: @MainActor () -> Void
    /// The chat a step down the list (1) or up it (-1) opened in the pane;
    /// nil while the window is narrow.
    let stepChat: (@MainActor (Int) -> Void)?
}

/// The open chat's search, for ⌘F (anotherim-js chat-actions.ts `Ctrl+F`).
struct ChatSearchOpener {
    let open: @MainActor () -> Void
}

extension FocusedValues {
    @Entry var mainActions: MainActions?
    @Entry var chatSearchOpener: ChatSearchOpener?
}

extension EnvironmentValues {
    /// Counts ⌘F's: the chat list's search field takes the keys at each
    /// (`ChatsListScreen`).
    @Entry var chatSearchRequests = 0
    /// Next and Previous Chat (`MainActions.stepChat`), for a text view
    /// that would take ⌃Tab before the menu hears it (`ComposerTextView`).
    @Entry var stepChat: (@MainActor (Int) -> Void)?
}
