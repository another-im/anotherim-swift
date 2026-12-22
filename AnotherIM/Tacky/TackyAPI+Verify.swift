import Foundation

// MARK: - Verifying the account's own devices (https://ns.another.im/verify/0)

extension TackyAPI {
    /// Ask our device `device` to compare, or answer the session running with it.
    func verifyStart(_ acc: String, device: Int) async throws -> TackyTypes.VerifySession {
        try await backend.call(TackyWire.Verify.start(acc: acc, device: device))
    }

    /// The person says the emoji or the fingerprints match.
    func verifyConfirm(_ acc: String, sid: String) async throws -> TackyTypes.VerifySession {
        try await backend.call(TackyWire.Verify.confirm(acc: acc, sid: sid))
    }

    /// End the session on both devices: `user` for a closed window, `mismatch` when the emoji differ.
    func verifyCancel(_ acc: String, sid: String, reason: String) async throws -> TackyTypes.VerifySession {
        try await backend.call(TackyWire.Verify.cancel(acc: acc, sid: sid, reason: reason))
    }

    /// The code the other device shows, scanned or pasted here.
    func verifyScan(_ acc: String, sid: String, uri: String) async throws -> TackyTypes.VerifySession {
        try await backend.call(TackyWire.Verify.scan(acc: acc, sid: sid, uri: uri))
    }

    /// The sessions running, and those that ended in the last minute.
    func verifySessions(_ acc: String) async throws -> [TackyTypes.VerifySession] {
        try await backend.call(TackyWire.Verify.sessions(acc: acc))
    }

    /// The account's other devices the person has not decided about, and those whose key changed.
    func verifyUndecided(_ acc: String) async throws -> [TackyTypes.OmemoTrust] {
        try await backend.call(TackyWire.Verify.undecided(acc: acc))
    }

    /// XEP-0450 automatic trust, per account; on unless the person turned it off.
    func omemoAutoTrust(_ acc: String) async throws -> Bool {
        try await backend.request(TackyWire.Omemo.autoTrust(acc: acc)).boolValue
    }

    func omemoSetAutoTrust(_ acc: String, enabled: Bool) async {
        await backend.tell(TackyWire.Omemo.setAutoTrust(acc: acc, enabled: enabled))
    }
}
