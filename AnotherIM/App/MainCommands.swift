import SwiftUI

/// The menu bar's commands on the Mac (and an iPad's keyboard): Settings
/// (⌘,), New Chat (⌘N) and Search Chats (⌘F), as the main window has them.
/// The window says what each does (`focusedSceneValue`, `MainScreen`); with
/// no main window up -- the lock screen, the welcome card -- they are off.
struct MainCommands: Commands {
    @FocusedValue(\.mainActions) private var actions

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
                actions?.searchChats()
            }
            .keyboardShortcut("f")
            .disabled(actions == nil)
        }
    }
}

/// What the main window does for `MainCommands`.
struct MainActions {
    let showSettings: @MainActor () -> Void
    let newChat: @MainActor () -> Void
    let searchChats: @MainActor () -> Void
}

extension FocusedValues {
    @Entry var mainActions: MainActions?
}

extension EnvironmentValues {
    /// Counts ⌘F's: the chat list's search field takes the keys at each
    /// (`ChatsListScreen`).
    @Entry var chatSearchRequests = 0
}
