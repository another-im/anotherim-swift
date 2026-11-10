import UIKit
import UniformTypeIdentifiers

extension UIPasteboard {
    /// How long a private copy stays on the pasteboard.
    static let privateCopyLifetime: TimeInterval = 120

    /// Copy text that is a secret or a message's words (an invitation link,
    /// picked messages, a card's address): this device only, no Universal
    /// Clipboard, and gone from the pasteboard after `lifetime`, as the
    /// sign-in link's Copy does (DeviceLinkSheet).
    func setPrivateString(_ text: String, lifetime: TimeInterval = UIPasteboard.privateCopyLifetime) {
        setItems(
            [[UTType.utf8PlainText.identifier: text]],
            options: [.localOnly: true, .expirationDate: Date(timeIntervalSinceNow: lifetime)]
        )
    }
}
