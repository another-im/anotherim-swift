import Foundation

// MARK: - Hats (XEP-0317)

extension TackyAPI {
    /// The room's hats.
    func mucHats(_ acc: String, jid: String) async throws -> [TackyTypes.Hat] {
        try await backend.call(TackyWire.Muc.hats(acc: acc, jid: jid))
    }

    /// Who wears which: one entry per address and hat.
    func mucAssignedHats(_ acc: String, jid: String) async throws -> [TackyTypes.Hat] {
        try await backend.call(TackyWire.Muc.assignedHats(acc: acc, jid: jid))
    }

    /// Make a hat, or change the title and colour of the one with that URI.
    func mucCreateHat(_ acc: String, jid: String, title: String, uri: String, hue: Double?) async throws {
        _ = try await backend.call(TackyWire.Muc.createHat(acc: acc, jid: jid, title: title, uri: uri, hue: hue))
    }

    /// Take the hat off everyone and remove it.
    func mucDestroyHat(_ acc: String, jid: String, uri: String) async throws {
        _ = try await backend.call(TackyWire.Muc.destroyHat(acc: acc, jid: jid, uri: uri))
    }

    /// Put the hat on `user` (a bare address), or take it off.
    func mucWearHat(_ acc: String, jid: String, uri: String, user: String, on: Bool) async throws {
        _ = try await backend.call(on
            ? TackyWire.Muc.assignHat(acc: acc, jid: jid, uri: uri, user: user)
            : TackyWire.Muc.unassignHat(acc: acc, jid: jid, uri: uri, user: user))
    }
}
