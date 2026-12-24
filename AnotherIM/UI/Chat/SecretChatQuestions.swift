import SwiftfulRouting
import SwiftUI

extension AnyRouter {
    @MainActor
    func confirmSecretEnd(name: String, _ end: @escaping @MainActor () -> Void) {
        ask(
            title: String(localized: "SecretChat.end.question", defaultValue: "End the secret chat with \(name)?"),
            message: String(localized: "SecretChat.end.message", defaultValue: "Its messages stay on this device"),
            confirm: String(localized: "SecretChat.end.confirm", defaultValue: "End"),
            end
        )
    }

    /// what goes is what Clear history clears, so in its words
    @MainActor
    func confirmSecretDelete(keepsHistory: Bool, _ delete: @escaping @MainActor () -> Void) {
        ask(
            title: String(localized: "SecretChat.delete.question", defaultValue: "Delete the secret chat?"),
            message: ClearHistory.message(keeps: keepsHistory),
            confirm: String(localized: "SecretChat.delete.confirm", defaultValue: "Delete"),
            delete
        )
    }

    @MainActor
    private func ask(title: String, message: String, confirm: String, _ action: @escaping @MainActor () -> Void) {
        showAlert(.alert, title: title, subtitle: message) {
            Button(role: .cancel) {} label: {
                Text(String(localized: .globalCancel))
            }
            Button(role: .destructive, action: action) {
                Text(confirm)
            }
        }
    }
}
