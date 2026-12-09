import Foundation

/// `conn <AuthError>`: why sign-in was refused. `code` is what to match (libtacky 1.3.7, 1.3.8), the
/// backend's `message` is for people; a refusal with no code is a credential the server refused.
struct AuthFailure: Equatable, Sendable {
    /// the server offered less than the account signed in with before: maybe an attack, nothing was sent
    static let downgradeRefused = "DOWNGRADE_REFUSED"
    /// the certificate is accepted only by a pin and the server offers nothing the pin allows
    static let certPinnedOnly = "CERT_PINNED_ONLY"
    /// the account requires SASL2 and the server offers none
    static let sasl2Required = "SASL2_REQUIRED"
    /// the account has SASL2 off and the server offers it alone
    static let sasl2Only = "SASL2_ONLY"

    let message: String
    let code: String
    /// the device's only credential, its link's token, was refused as dead: link the device again
    let relink: Bool
    /// not refused: another session took this one's place, and the session stopped redialling
    let replaced: Bool

    init(message: String, code: String = "", relink: Bool = false, replaced: Bool = false) {
        self.message = message
        self.code = code
        self.relink = relink
        self.replaced = replaced
    }

    init(_ args: JSONValue) {
        self.init(
            message: args["message"].stringValue, code: args["code"].stringValue,
            relink: args["relink"].boolValue, replaced: args["replaced"].boolValue
        )
    }

    /// whether the password or token was what the server refused
    var isBadCredential: Bool {
        code.isEmpty && !relink && !replaced
    }

    /// The words for the person; nil for a refused credential, which the caller words itself. A
    /// refused downgrade offers nothing to lower: libtacky asks a host not to.
    var text: String? {
        if replaced {
            return String(localized: "SignIn.error.replaced", defaultValue: "Signed in elsewhere: another session took this one's place.")
        }
        if relink {
            return String(localized: "SignIn.error.relink", defaultValue: "This device's link no longer works. Link it again from a signed-in device.")
        }
        switch code {
        case Self.downgradeRefused:
            return String(
                localized: "SignIn.error.downgradeRefused",
                defaultValue: "The server offered a weaker sign-in than before, so nothing was sent. Someone may be interfering with the connection."
            )

        case Self.certPinnedOnly:
            return String(
                localized: "SignIn.error.certPinnedOnly",
                defaultValue: "The server's certificate is trusted only by its pin, and the server offers no sign-in the pin allows. Nothing was sent."
            )

        case Self.sasl2Required:
            return String(localized: "SignIn.error.sasl2Required", defaultValue: "The server does not offer the sign-in this account requires (SASL2). Nothing was sent.")

        case Self.sasl2Only:
            return String(localized: "SignIn.error.sasl2Only", defaultValue: "The server offers only SASL2 sign-in, which is off for this account.")

        case "":
            return nil

        default:
            return message.isEmpty ? nil : message
        }
    }

    /// what a wait for the session throws: a refused credential as `authenticationFailed`, anything
    /// else as `signInRefused` with its own words
    var error: XMPPError {
        if let text, !isBadCredential {
            return XMPPError(.signInRefused, text)
        }
        return XMPPError(.authenticationFailed, message.isEmpty ? "Sign-in failed." : message)
    }
}
