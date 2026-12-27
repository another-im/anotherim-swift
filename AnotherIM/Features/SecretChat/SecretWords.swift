import Foundation

/// what a secret chat says of itself (anotherim-js views/secret-words.ts), one place for the list, the header and the chat
enum SecretWords {
    static var title: String {
        String(localized: "SecretChat.title", defaultValue: "Secret chat")
    }

    static var accept: String {
        String(localized: "SecretChat.accept", defaultValue: "Accept")
    }

    static var decline: String {
        String(localized: "SecretChat.decline", defaultValue: "Decline")
    }

    static var end: String {
        String(localized: "SecretChat.end", defaultValue: "End secret chat…")
    }

    static var delete: String {
        String(localized: "SecretChat.delete", defaultValue: "Delete secret chat…")
    }

    /// the list row's line while there is no message to show
    static func listLine(_ entry: ChatEntry) -> String {
        switch entry.raw["otr_state"].stringValue {
        case "pending": String(localized: "SecretChat.list.asks", defaultValue: "Wants a secret chat")
        case "awaiting": String(localized: "SecretChat.list.waiting", defaultValue: "Waiting for their device…")
        case "encrypted": String(localized: "SecretChat.list.started", defaultValue: "Secret chat started")
        case "finished": String(localized: "SecretChat.list.ended", defaultValue: "Secret chat ended")
        default: title
        }
    }

    /// libtacky's refusals, and why a secret chat does not start
    static func error(_ error: any Error) -> String {
        if let refusal = error as? SecretChatRefusal { return words(refusal) }
        return XMPPError.from(error).message
    }

    static func words(_ refusal: SecretChatRefusal) -> String {
        switch refusal {
        case .disabled: String(localized: "SecretChat.refused.disabled", defaultValue: "Secret chats are turned off on this device")
        case .muc: String(localized: "SecretChat.refused.room", defaultValue: "A group cannot have a secret chat")
        case .stranger: String(localized: "SecretChat.refused.stranger", defaultValue: "A secret chat is only for your contacts")
        case .self: String(localized: "SecretChat.refused.self", defaultValue: "You cannot start a secret chat with yourself")
        case .unsupported: String(localized: "SecretChat.refused.unsupported", defaultValue: "No device of theirs supports secret chats")
        case .offline: String(localized: "SecretChat.refused.offline", defaultValue: "No device of theirs is online. A secret chat needs one")
        }
    }

    static var restart: String {
        String(localized: "SecretChat.restart", defaultValue: "Start again")
    }

    static var start: String {
        String(localized: "SecretChat.start", defaultValue: "Start secret chat")
    }

    static func with(_ name: String) -> String {
        String(localized: "SecretChat.with", defaultValue: "Secret chat with \(name)")
    }

    /// a phone lets the conversation go with the app, a Mac does not
    static var lasts: String? {
        #if targetEnvironment(macCatalyst)
            nil
        #else
            String(localized: "SecretChat.lasts", defaultValue: "The conversation lasts while you both have the app open")
        #endif
    }

    /// the line under the name: what the gate says, in short, and nothing of what the strip asks
    static func header(_ phase: SecretSession.Phase, failure: SecretSession.Failure?, name: String, isAway: Bool = false) -> String {
        switch phase {
        case .finished(byPeer: true): String(localized: "SecretChat.header.endedBy", defaultValue: "Ended by \(name)")
        case .encrypted where isAway: String(localized: "SecretChat.header.offline", defaultValue: "Offline")
        case .requested: String(localized: "SecretChat.header.asks", defaultValue: "Asks for a secret chat")
        case .awaiting: String(localized: "SecretChat.header.waiting", defaultValue: "Waiting…")
        case .encrypted(.untrusted), .keyChanged: title
        case .encrypted: String(localized: "SecretChat.header.verified", defaultValue: "Verified")

        case .plaintext, .finished:
            switch failure {
            case .noAnswer: String(localized: "SecretChat.header.noAnswer", defaultValue: "Did not answer")
            case .unreachable: String(localized: "SecretChat.header.unreachable", defaultValue: "Could not be reached")
            case .unreadable, .peer, nil: String(localized: "SecretChat.header.ended", defaultValue: "Ended")
            }
        }
    }

    /// over the button in the composer's place: why nothing can be written now
    static func gate(_ phase: SecretSession.Phase, failure: SecretSession.Failure?, name: String, left: Bool = false) -> String {
        switch phase {
        case .requested: return String(localized: "SecretChat.gate.asks", defaultValue: "\(name) asks for a secret chat")
        case .awaiting: return String(localized: "SecretChat.gate.waiting", defaultValue: "Waiting for \(name)…")
        case .keyChanged: return keyChanged(name)

        // the strip says that they are offline
        case .encrypted: return String(localized: "SecretChat.gate.offline", defaultValue: "Nothing can be sent until \(name) is back online")

        // the strip says who ended it
        case .finished(byPeer: true): return String(localized: "SecretChat.gate.nothing", defaultValue: "Nothing can be sent until it is started again")
        case .plaintext, .finished: break
        }
        if let failure { return words(failure, name: name) }
        return left
            ? String(localized: "SecretChat.gate.left", defaultValue: "The secret chat ended when you left the app")
            : String(localized: "SecretChat.gate.ended", defaultValue: "The secret chat has ended")
    }

    static func endedBy(_ name: String) -> String {
        String(localized: "SecretChat.gate.endedBy", defaultValue: "\(name) ended the secret chat")
    }

    static func away(_ name: String) -> String {
        String(localized: "SecretChat.strip.offline", defaultValue: "\(name) went offline")
    }

    static func keyChanged(_ name: String) -> String {
        String(localized: "SecretChat.keyChanged", defaultValue: "\(name)’s key changed. Nothing is sent until you look at the new one")
    }

    static func words(_ failure: SecretSession.Failure, name: String) -> String {
        switch failure {
        case .noAnswer: String(localized: "SecretChat.failure.noAnswer", defaultValue: "\(name) did not answer. Their app may be closed")
        case .unreachable: String(localized: "SecretChat.failure.unreachable", defaultValue: "\(name)’s device could not be reached. It may have gone offline")
        case .unreadable: String(localized: "SecretChat.failure.unreadable", defaultValue: "A message arrived that could not be read; the other side was told")
        case .peer: String(localized: "SecretChat.failure.peer", defaultValue: "Something went wrong on \(name)’s device. Your messages may not have arrived")
        }
    }

    // MARK: Verification

    static var verify: String {
        String(localized: "SecretChat.verify", defaultValue: "Verify…")
    }

    static func whoIsThere(_ name: String) -> String {
        String(localized: "SecretChat.strip.unverified", defaultValue: "Make sure it is \(name) at the other end")
    }

    static var answer: String {
        String(localized: "SecretChat.answer", defaultValue: "Answer")
    }

    static var tryAgain: String {
        String(localized: "SecretChat.tryAgain", defaultValue: "Try again")
    }

    static var mismatch: String {
        String(localized: "SecretChat.verify.failed", defaultValue: "The answers did not match")
    }

    static var cancelled: String {
        String(localized: "SecretChat.verify.cancelled", defaultValue: "The verification was cancelled")
    }

    static func verified(_ name: String) -> String {
        String(localized: "SecretChat.verify.done", defaultValue: "Verified: \(name) gave the same answer")
    }

    static func asks(_ question: String, name: String) -> String {
        question.isEmpty
            ? String(localized: "SecretChat.strip.asksSecret", defaultValue: "\(name) asks you to verify with a shared secret")
            : String(localized: "SecretChat.strip.asks", defaultValue: "\(name) asks you to verify: \(question)")
    }
}
