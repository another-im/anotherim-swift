import Foundation

/// What the OMEMO keys window does beyond the trust list itself
/// (anotherim-js state/omemo.ts and state/omemo-chat.ts): the chat's state
/// and mode, a key's trust as Verified, Accepted or Not trusted, a changed
/// key accepted, the inactive keys cleared.
extension OMEMODevicesModel {
    /// `omemo chat_state` and `omemo mode`, kept unless a newer refresh began.
    func readChatState(epoch current: Int) async {
        guard let api = api() else { return }
        if let state = try? await api.omemoChatState(owner.rawValue, jid: peer.rawValue), current == epoch {
            chatState = state
        }
        if let mode = try? await api.omemoMode(owner.rawValue, jid: peer.rawValue), current == epoch {
            self.mode = mode
        }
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
    /// False when the device has another key than `device` shows: nothing changed, and the list is read again.
    @discardableResult
    func setLevel(_ device: OMEMODevice, _ level: OMEMOTrustLevel) async -> Bool {
        guard let api = api() else { return true }
        let taken = await api.omemoTrust(
            owner.rawValue, jid: peer.rawValue, device: device.id, state: level == .untrusted ? "untrusted" : "trusted",
            blind: level == .accepted, fingerprint: device.fingerprint
        )
        if !taken { await refresh() }
        return taken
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
            await setLevel(device, level)
        }
    }

    /// The keys a scanned or pasted code names set Verified on their devices (verify-keys.ts `verifyScanned`).
    func verify(code: String) async -> OMEMOCodeResult {
        guard OMEMOKeyCode.parse(code) != nil else { return .unreadable }
        guard let matched = OMEMOKeyCode.matches(code, contact: peer.rawValue, devices: devices) else { return .someoneElse }
        guard !matched.isEmpty else { return .noMatch }
        guard let api = api() else { return .failed }
        var refusals: [any Error] = []
        for device in matched where device.level != .verified {
            do {
                try await api.omemoVerify(owner.rawValue, jid: peer.rawValue, device: device.id, fingerprint: device.fingerprint)
            } catch {
                refusals.append(error)
            }
        }
        guard !refusals.isEmpty else { return .verified(matched.count) }
        await refresh()
        if refusals.contains(where: TackyAPI.isAnotherKey) { return .keyChanged }
        return refusals.count < matched.count ? .partly : .failed
    }

    /// The keys "Set all keys to …?" asks about, taken once as the question shows (the owner, 2026-12-11): the
    /// active keys not already at `level`, the refused ones apart (trust-list.ts `#setAll`).
    func setAllPlan(_ level: OMEMOTrustLevel) -> OMEMOSetAllPlan {
        let keys = devices.filter { $0.hasTrustMenu && $0.level != level }
        let refused = level == .untrusted ? [] : keys.filter { $0.level == .untrusted }
        return OMEMOSetAllPlan(level: level, plain: keys.filter { !refused.contains($0) }, refused: refused)
    }

    /// The level on the keys the question named, the refused ones only with `withRefused`. A key that came after
    /// the question is not among them; one whose key changed since, or that went, is skipped. False when libtacky
    /// refused one for that.
    @discardableResult
    func setAllLevel(_ plan: OMEMOSetAllPlan, withRefused: Bool) async -> Bool {
        var taken = true
        for asked in plan.plain + (withRefused ? plan.refused : []) {
            guard let now = devices.first(where: { $0.id == asked.id }), now.hasTrustMenu, now.fingerprint == asked.fingerprint else { continue }
            if await !setLevel(asked, plan.level) { taken = false }
        }
        return taken
    }

    /// The level every active key that has a menu shares, for "Set all keys…" to tick.
    var commonLevel: OMEMOTrustLevel? {
        let levels = Set(devices.filter(\.hasTrustMenu).map(\.level))
        return levels.count == 1 ? levels.first ?? nil : nil
    }

    /// Take the key a device claims now (`omemo accept_identity`), after the user checked it.
    func acceptKey(_ device: Int, fingerprint: String) async throws {
        guard let api = api() else { return }
        do {
            try await api.omemoAcceptIdentity(owner.rawValue, jid: peer.rawValue, device: device, fingerprint: fingerprint)
        } catch {
            if TackyAPI.isAnotherKey(error) { await refresh() }
            throw error
        }
        await refresh()
    }

    /// "Remove unused keys…": every device no list names any more (`omemo forget_inactive`).
    func forgetInactive() async throws {
        guard let api = api() else { return }
        _ = try await api.omemoForgetInactive(owner.rawValue, jid: peer.rawValue)
        await refresh()
    }
}

/// What a "Set all keys to …?" question names: the level and the keys on the list as it showed, the refused apart.
struct OMEMOSetAllPlan: Equatable {
    let level: OMEMOTrustLevel
    let plain: [OMEMODevice]
    let refused: [OMEMODevice]
}

/// What a code of the contact's keys did.
enum OMEMOCodeResult: Equatable {
    case unreadable, someoneElse, noMatch, keyChanged
    /// refused for a reason the person can do nothing about: some of the keys, or all
    case partly, failed
    case verified(Int)
}
