import Foundation

/// A Muji call never goes unencrypted on its own (libtacky 1.3.0-rc9): `groupcall start`, `invite` and
/// `join` from a contact's chat refuse a call libtacky can tell would not be encrypted ({TACKY GROUPCALL
/// ENCRYPTED}, "the contact's client cannot encrypt a call, ..."), and a leg whose participant could not
/// encrypt fails closed with `<Warning>` code `unsealed`. The app asks "Call without encryption?" and
/// only a yes sends `allow_clear` (anotherim-js state/group-calls.ts `joinGroupCall`,
/// state/group-call-grid.ts `#askClear`). The wire carries the refusal's words alone, not its errorcode.
enum GroupCallClear {
    /// the `<Warning>` code of a leg refused for want of encryption
    static let unsealedCode = "unsealed"
    /// the `<Warning>` code of something that went unencrypted on the user's yes
    static let unencryptedCode = "unencrypted"

    /// whether a refused start or join is libtacky's "this call cannot be encrypted", the one refusal
    /// that is a question rather than an error
    static func isRefusal(_ error: any Error) -> Bool {
        isRefusal(XMPPError.from(error).message)
    }

    static func isRefusal(_ message: String) -> Bool {
        message.range(of: "cannot encrypt a call|GROUPCALL ENCRYPTED", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Whether a mid-call `unsealed` warning is worth the question: a yes helps a call of three or
    /// more; in a call of two the other side has likely left already, so the warning's toast says it.
    static func asksMidCall(code: String, kind: String, count: Int) -> Bool {
        code == unsealedCode && kind.isEmpty && count > 2
    }

    // the question and the call's mark, anotherim-js's words

    static var askTitle: String {
        String(localized: "Rooms.call.clear.title", defaultValue: "Call without encryption?")
    }

    static var askMessage: String {
        String(localized: "Rooms.call.clear.message", defaultValue: "Someone's app cannot encrypt this call.")
    }

    static var askConfirm: String {
        String(localized: "Rooms.call.clear.confirm", defaultValue: "Call anyway")
    }

    static var unencryptedMark: String {
        String(localized: "Rooms.call.notEncrypted", defaultValue: "Not end-to-end encrypted")
    }
}
