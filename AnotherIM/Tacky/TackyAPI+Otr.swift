import Foundation

// MARK: - OTR secret chats (libtacky's `otr`, XEP-0364)

/// why libtacky starts no secret chat, the last word of its `no secret chat with <jid>: <why>`
enum SecretChatRefusal: String, Error, Equatable {
    case disabled, muc, stranger, `self`, offline
    /// ours, before anything is asked: no client of theirs online announces OTR
    case unsupported

    init?(_ error: any Error) {
        guard let words = (error as? TackyError)?.backendMessage, words.hasPrefix("no secret chat with "),
              let colon = words.range(of: ": ", options: .backwards)
        else { return nil }
        self.init(rawValue: String(words[colon.upperBound...]))
    }
}

extension TackyAPI {
    /// a full jid asks that device, a bare one the best device online; answers the secret chat's jid, always a full one
    func otrStart(_ acc: String, jid: String) async throws -> String {
        do {
            return try await backend.call(TackyWire.Otr.start(acc: acc, jid: jid))
        } catch {
            throw SecretChatRefusal(error) ?? error
        }
    }

    /// the contact's devices online now, full jids, most available first
    func otrResources(_ acc: String, jid: String) async throws -> [String] {
        try await backend.call(TackyWire.Otr.resources(acc: acc, jid: jid))
    }

    func otrState(_ acc: String, jid: String) async throws -> TackyTypes.OtrStateReply {
        try await backend.call(TackyWire.Otr.state(acc: acc, jid: jid))
    }

    func otrAccept(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Otr.accept(acc: acc, jid: jid))
    }

    func otrDecline(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Otr.decline(acc: acc, jid: jid))
    }

    /// the session ends, the chat and its history stay
    func otrEnd(_ acc: String, jid: String, timeout: Duration = TackyBackend.defaultTimeout) async throws {
        _ = try await backend.request(TackyWire.Otr.end(acc: acc, jid: jid), timeout: timeout)
    }

    /// the session ends and the chat goes with its history
    func otrForget(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Otr.forget(acc: acc, jid: jid))
    }

    /// this device's own fingerprint; the peer's comes with the state
    func otrOwnFingerprint(_ acc: String) async throws -> String {
        try await backend.call(TackyWire.Otr.fingerprint(acc: acc))
    }

    /// `fingerprint` is the one the person was shown: refused when the key has changed since
    func otrVerify(_ acc: String, jid: String, fingerprint: String, verified: Bool) async throws {
        _ = try await backend.request(TackyWire.Otr.verify(acc: acc, fingerprint: fingerprint, jid: jid, value: verified))
    }

    func otrSmpStart(_ acc: String, jid: String, secret: String, question: String = "") async throws {
        _ = try await backend.request(TackyWire.Otr.smpStart(acc: acc, jid: jid, secret: secret, question: question.isEmpty ? nil : question))
    }

    func otrSmpRespond(_ acc: String, jid: String, secret: String) async throws {
        _ = try await backend.request(TackyWire.Otr.smpRespond(acc: acc, jid: jid, secret: secret))
    }

    func otrSmpAbort(_ acc: String, jid: String) async throws {
        _ = try await backend.request(TackyWire.Otr.smpAbort(acc: acc, jid: jid))
    }
}
