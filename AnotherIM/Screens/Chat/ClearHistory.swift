import Foundation

/// "Clear history…": a chat's messages off this device (`message clear_history`), asked first in the words
/// of "Keep message history" (`preserve_history`), as anotherim-js local-delete.ts asks
enum ClearHistory {
    static var menuTitle: String {
        String(localized: "ClearHistory.menu", defaultValue: "Clear history…")
    }

    static var question: String {
        String(localized: "ClearHistory.question", defaultValue: "Clear the history?")
    }

    static var confirm: String {
        String(localized: "ClearHistory.confirm", defaultValue: "Clear")
    }

    /// kept: the rows go to this device's archive; not kept: they and their files are deleted
    static func message(keeps: Bool) -> String {
        keeps
            ? String(localized: "ClearHistory.kept", defaultValue: "The messages leave this chat but stay in this device’s archive. Nothing is deleted elsewhere.")
            : String(localized: "ClearHistory.deleted", defaultValue: "The messages and their files are deleted from this device only.")
    }
}
