import Foundation

/// What the OMEMO keys window does beyond the trust list itself
/// (anotherim-js state/omemo.ts and state/omemo-chat.ts): the chat's state
/// and mode, a key's trust as Verified, Accepted or Not trusted, a changed
/// key accepted, the inactive keys cleared.
extension OMEMODevicesModel {
    /// `omemo chat_state` and `omemo mode`, kept unless a newer refresh began.
    func readChatState(epoch current: Int) async {
        guard let api = api() else { return }
        let state = try? await api.omemoChatState(owner.rawValue, jid: peer.rawValue)
        let mode = try? await api.omemoMode(owner.rawValue, jid: peer.rawValue)
        guard current == epoch else { return }
        if let state { update(\.chatState, state) }
        if let mode { update(\.mode, mode) }
    }

    /// "Only devices with modern encryption" (views/modern-only.ts): on is
    /// `modern`, off `auto`; a `legacy` set elsewhere reads as off. Moves
    /// at once, and back with the backend's refusal thrown.
    func setModernOnly(_ on: Bool) async throws {
        guard !isOwn, let api = api() else { return }
        let old = mode
        mode = on ? .modern : .auto
        do {
            try await api.omemoSetMode(owner.rawValue, jid: peer.rawValue, mode: on ? .modern : .auto)
        } catch {
            mode = old
            throw error
        }
    }

    /// A key's trust from the menu: Verified is `trusted`, Accepted the same
    /// with `blind`, Not trusted `untrusted`. The new list comes as `omemo TrustList`.
    func setLevel(_ device: Int, _ level: OMEMOTrustLevel) async {
        guard let api = api() else { return }
        switch level {
        case .verified: await api.omemoTrust(owner.rawValue, jid: peer.rawValue, device: device, state: "trusted")
        case .accepted: await api.omemoTrust(owner.rawValue, jid: peer.rawValue, device: device, state: "trusted", blind: true)
        case .untrusted: await api.omemoTrust(owner.rawValue, jid: peer.rawValue, device: device, state: "untrusted")
        }
    }

    /// The active keys "Set all keys…" would change to `level`; the refused
    /// ones only with `withRefused` (trust-list.ts `#setAll`).
    func keysToSet(_ level: OMEMOTrustLevel, withRefused: Bool) -> [OMEMODevice] {
        devices.filter { device in
            device.hasTrustMenu && device.level != level && (withRefused || level == .untrusted || device.level != .untrusted)
        }
    }

    func setAllLevel(_ level: OMEMOTrustLevel, withRefused: Bool) async {
        for device in keysToSet(level, withRefused: withRefused) {
            await setLevel(device.id, level)
        }
    }

    /// The level every active key that has a menu shares, for "Set all keys…" to tick.
    var commonLevel: OMEMOTrustLevel? {
        let levels = Set(devices.filter(\.hasTrustMenu).map(\.level))
        return levels.count == 1 ? levels.first ?? nil : nil
    }

    /// Take the key a device claims now (`omemo accept_identity`), after the user checked it.
    func acceptKey(_ device: Int, fingerprint: String) async throws {
        guard let api = api() else { return }
        try await api.omemoAcceptIdentity(owner.rawValue, jid: peer.rawValue, device: device, fingerprint: fingerprint)
        await refresh()
    }

    /// "Remove unused keys…": every device no list names any more (`omemo forget_inactive`).
    func forgetInactive() async throws {
        guard let api = api() else { return }
        _ = try await api.omemoForgetInactive(owner.rawValue, jid: peer.rawValue)
        await refresh()
    }
}
