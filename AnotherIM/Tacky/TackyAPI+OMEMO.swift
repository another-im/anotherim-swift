import Foundation

// MARK: - OMEMO

extension TackyAPI {
    func omemoTrustList(_ acc: String, jid: String) async throws -> [OmemoTrustRow] {
        try await backend.request(TackyWire.Omemo.trustList(acc: acc, jid: jid)).arrayValue.map(OmemoTrustRow.init)
    }

    /// A notify; the outcome is `omemo Enabled`.
    func omemoSetEnabled(_ acc: String, jid: String, enabled: Bool) async {
        await backend.tell(TackyWire.Omemo.setEnabled(acc: acc, jid: jid, value: enabled))
    }

    func omemoIsEnabled(_ acc: String, jid: String) async throws -> Bool {
        try await backend.request(TackyWire.Omemo.isEnabled(acc: acc, jid: jid)).boolValue
    }

    /// Whether a chat is encrypted, whether that is the user's choice, and why.
    func omemoChatState(_ acc: String, jid: String) async throws -> TackyTypes.OmemoChatState {
        try await backend.call(TackyWire.Omemo.chatState(acc: acc, jid: jid))
    }

    /// What OMEMO can do in a room, by its bare JID; `omemo RoomStatus` follows each change.
    func omemoRoomStatus(_ acc: String, jid: String) async throws -> TackyTypes.OmemoRoomStatus {
        try await backend.call(TackyWire.Omemo.roomStatus(acc: acc, jid: jid))
    }

    /// Our own published identities, read from the server.
    func omemoOwnDevices(_ acc: String) async throws -> [TackyTypes.OmemoOwnDevice] {
        try await backend.call(TackyWire.Omemo.ownDevices(acc: acc))
    }

    /// Take one of our other devices off our device lists and delete its keys.
    @discardableResult
    func omemoWipeOwnDevice(_ acc: String, device: Int) async throws -> TackyTypes.OmemoWipe {
        try await backend.call(TackyWire.Omemo.wipeOwnDevice(acc: acc, device: device))
    }

    /// "Clear inactive devices": the keys of a JID's devices no list names any more; answers how many.
    @discardableResult
    func omemoForgetInactive(_ acc: String, jid: String) async throws -> Int {
        try await backend.call(TackyWire.Omemo.forgetInactive(acc: acc, jid: jid))
    }

    func omemoSetDeviceLabel(_ acc: String, label: String) async {
        await backend.tell(TackyWire.Omemo.setDeviceLabel(acc: acc, label: label))
    }

    func omemoSetBlindTrust(_ acc: String, enabled: Bool) async {
        await backend.tell(TackyWire.Omemo.setBlindTrust(acc: acc, value: enabled))
    }

    func omemoBlindTrust(_ acc: String) async throws -> Bool {
        try await backend.request(TackyWire.Omemo.blindTrust(acc: acc)).boolValue
    }

    func omemoOwnFingerprint(_ acc: String) async throws -> String {
        try await backend.request(TackyWire.Omemo.ownFingerprint(acc: acc)).stringValue
    }

    func omemoDeviceID(_ acc: String) async throws -> Int {
        try await backend.request(TackyWire.Omemo.deviceId(acc: acc)).intValue
    }

    /// A device's label; for this device, the one `omemo set_device_label`
    /// kept (the client's name when none was set), OMEMO 2 on or off.
    func omemoDeviceLabel(_ acc: String, jid: String, device: Int) async throws -> String {
        try await backend.request(TackyWire.Omemo.deviceLabel(acc: acc, device: device, jid: jid)).stringValue
    }

    /// `trusted`, `untrusted`, `undecided`; one notify per device. `blind`
    /// trusts without the user having compared the key: the device reads
    /// as trusted but not verified, as blind trust would have taken it.
    func omemoTrust(_ acc: String, jid: String, device: Int, state: String, blind: Bool = false) async {
        await backend.tell(TackyWire.Omemo.trust(acc: acc, device: device, jid: jid, state: state, blind: blind ? true : nil))
    }

    /// Fetch the peer's keys ahead of the first send; notify only.
    func omemoPrepareChat(_ acc: String, jid: String) async {
        await backend.tell(TackyWire.Omemo.prepareChat(acc: acc, jid: jid))
    }

    /// Re-key every known device of the peer now (a fresh bundle and a key
    /// transport each); trust is untouched. Replies with how many; refused
    /// while no device of the peer is known.
    @discardableResult
    func omemoResetSessions(_ acc: String, jid: String) async throws -> Int {
        try await backend.request(TackyWire.Omemo.resetSessions(acc: acc, jid: jid)).intValue
    }

    /// Re-emit the trust list, the enabled state and blind trust, for a screen
    /// that attaches. The backend's `pull` repeats one event per call and
    /// needs its name (omemo.tcl), so this is three frames.
    func omemoPull(_ acc: String, jid: String) async {
        for event in ["TrustList", "Enabled", "BlindTrust"] {
            await backend.tell(TackyWire.Omemo.pull(acc: acc, event: event, jid: jid))
        }
    }

    /// Have `omemo NewDevice` told again for every device of every JID
    /// still waiting for the user's word, for an app that was not there
    /// when it first came. Since libtacky 1.2.0 a pull before the account's
    /// trust list is read waits for it, so a device another of our devices
    /// decided about meanwhile is not told.
    func omemoPullNewDevices(_ acc: String) async {
        await backend.tell(TackyWire.Omemo.pull(acc: acc, event: "NewDevice"))
    }
}
