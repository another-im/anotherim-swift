import Foundation

/// A Muji call never goes unencrypted on its own (libtacky 1.3.0-rc9, the
/// owner's ruling of 2026-11-30): `groupcall start`, `invite` and `join`
/// refuse a call that could not be encrypted ({TACKY GROUPCALL ENCRYPTED},
/// "the contact's client cannot encrypt a call, ..."), and a leg whose
/// participant could not encrypt fails closed with `<Warning>` code
/// `unsealed`. The app asks "Call without encryption?" and only a yes
/// sends `allow_clear` (anotherim-js `state/group-calls.ts`
/// `joinGroupCall`, `state/group-call-grid.ts` `#askClear`).
///
/// Written blind on 2026-11-30 (TACKY-MIGRATION.md §13).
enum GroupCallClear {
    /// The `<Warning>` code of a leg refused for want of encryption.
    static let unsealedCode = "unsealed"

    /// Whether a refused start or join is libtacky's "this call cannot be
    /// encrypted", the one refusal that is a question rather than an error.
    static func isRefusal(_ error: any Error) -> Bool {
        let why = (error as? TackyError)?.backendMessage ?? XMPPError.from(error).message
        return isRefusal(why)
    }

    static func isRefusal(_ message: String) -> Bool {
        message.range(of: "cannot encrypt a call|GROUPCALL ENCRYPTED", options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Whether a mid-call `unsealed` warning is worth the question: a yes
    /// helps a call of three or more; in a call of two the other side has
    /// likely left already, so the warning's toast says it and nothing is asked.
    static func asksMidCall(code: String?, kind: String?, count: Int) -> Bool {
        code == unsealedCode && (kind ?? "").isEmpty && count > 2
    }

    // the question's words, anotherim-js's, for the kit's alerts

    static var askTitle: String {
        String(localized: "Rooms.call.clear.title", defaultValue: "Call without encryption?")
    }

    static var askMessage: String {
        String(localized: "Rooms.call.clear.message", defaultValue: "Someone's app cannot encrypt this call.")
    }

    static var askConfirm: String {
        String(localized: "Rooms.call.clear.confirm", defaultValue: "Call anyway")
    }
}
