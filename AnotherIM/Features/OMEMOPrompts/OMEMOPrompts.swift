import CryptoKit
import SwiftUI

/// What libtacky asks the user about OMEMO keys, app-wide.
///
/// `omemo NewDevice`: a device whose key came in and that nothing is
/// encrypted to until the user decides -- blind trust is off, or a device of
/// that JID is verified, so blind trust does not take it -- a contact's, or
/// one of our own account's. A contact's is answered with `omemo trust`:
/// trusted (the user compared the key: verified), trusted with `blind`
/// (taken unchecked, as blind trust would have), or untrusted. One of our
/// own is verified by comparing (`OwnVerify`) or refused; libtacky takes no
/// trust by a tap for it. The event is sent once per device;
/// what waited while the app was not listening is told again by `omemo pull`
/// with `NewDevice`, sent per account once the store is open.
///
/// `omemo FingerprintChanged`: a device's identity key changed. When the
/// change waits for the user (the trust list's `new_fingerprint`: a device
/// now `compromised`, or a trusted or untrusted one that keeps its trust on
/// the old key), `omemo accept_identity` takes a contact's new key -- only if
/// it is still the one shown; our own device's is compared again. The same event follows a change blind trust took by
/// itself; that one asks nothing.
///
/// One question at a time, from the root screen (`OMEMOPromptSheet`); the
/// rest wait in `omemoPromptQueue`, one per device. Each is checked against
/// the trust list before it is shown, so a device decided meanwhile -- on
/// the contact page, or by another of our devices -- is not asked about.
struct OMEMOPrompt: Equatable, Sendable, Identifiable {
    enum Kind: Equatable, Sendable {
        /// `own`: a device of our own account.
        case newDevice(own: Bool)
        case keyChanged
    }

    let kind: Kind
    let account: BareJID
    /// The device's bare JID, lowercased: the contact's, or the account's own.
    let jid: String
    let device: Int
    /// Hex; for `.keyChanged` the key the device claims now.
    let fingerprint: String
    /// The device's name (`DeviceName`); `""` when none is known.
    var name = ""

    var id: String { "\(account.rawValue)|\(jid)|\(device)" }

    /// A device of the account itself: it is verified by comparing (`OwnVerify`), never trusted by a tap.
    var isOwnDevice: Bool {
        kind == .newDevice(own: true) || jid == account.rawValue
    }

    init(kind: Kind, account: BareJID, jid: String, device: Int, fingerprint: String) {
        self.kind = kind
        self.account = account
        self.jid = jid.lowercased()
        self.device = device
        self.fingerprint = fingerprint
    }

    /// The question an event asks, if it asks one.
    init?(_ event: XMPPEvent) {
        guard let account = event.account else { return nil }
        switch event.kind {
        case .omemoNewDevice(let new):
            self.init(kind: .newDevice(own: new.own), account: account, jid: new.jid, device: new.device, fingerprint: new.fingerprint)

        case .omemoFingerprintChanged(let jid, let device, let fingerprint) where !jid.isEmpty:
            self.init(kind: .keyChanged, account: account, jid: jid, device: device, fingerprint: fingerprint)

        default:
            return nil
        }
    }

    /// The same question as the trust list has it now, or nil when it no
    /// longer waits: a new device no longer undecided (or refused before its
    /// key came, `pending`), a changed key accepted or none recorded. The
    /// fingerprint is the list's, so what is accepted is what was shown.
    func current(in rows: [OmemoTrustRow]) -> OMEMOPrompt? {
        guard let row = rows.first(where: { $0.device == device && ($0.jid.isEmpty || $0.jid == jid) }) else { return nil }
        switch kind {
        case .newDevice:
            guard row.trust == "undecided", row.pending.isEmpty, !row.fingerprint.isEmpty else { return nil }
            return OMEMOPrompt(kind: kind, account: account, jid: jid, device: device, fingerprint: row.fingerprint)

        case .keyChanged:
            guard !row.newFingerprint.isEmpty else { return nil }
            return OMEMOPrompt(kind: kind, account: account, jid: jid, device: device, fingerprint: row.newFingerprint)
        }
    }
}

/// The user's word on a new device (`.later` for either kind leaves it as it is, `.comparing` gives way to the
/// comparison's own sheet).
enum OMEMOPromptAnswer: Equatable, Sendable {
    case verified
    case blind
    case declined
    case acceptKey
    case later
    case comparing
}

/// the questions put off with Later: not asked by themselves again until the device's key is another one. kept as
/// digests, so who the user writes to is not readable outside the encrypted store
struct OMEMOLater {
    static let key = "omemo.later"

    private let defaults: UserDefaults?
    private var digests: Set<String>

    /// `defaults` nil keeps them for this object's life only
    init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        digests = Set(defaults?.stringArray(forKey: Self.key) ?? [])
    }

    func contains(_ prompt: OMEMOPrompt) -> Bool {
        digests.contains(Self.digest(prompt))
    }

    mutating func insert(_ prompt: OMEMOPrompt) {
        digests.insert(Self.digest(prompt))
        defaults?.set(digests.sorted(), forKey: Self.key)
    }

    mutating func removeAll() {
        digests = []
        defaults?.removeObject(forKey: Self.key)
    }

    private static func digest(_ prompt: OMEMOPrompt) -> String {
        let question = "\(prompt.id)|\(prompt.kind == .keyChanged ? "changed" : "new")|\(prompt.fingerprint)"
        return SHA256.hash(data: Data(question.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - The queue

extension AppEnvironment {
    /// Queue a question an `omemo` event asks, once the trust list says it
    /// still waits. A newer one about the same device replaces the older
    /// (a key changed after the device was announced shows the new key).
    func noteOMEMOPrompt(_ prompt: OMEMOPrompt) async {
        let drops = omemoPromptDrops
        guard let checked = await checkedOMEMOPrompt(prompt), drops == omemoPromptDrops, !omemoLater.contains(checked) else { return }
        omemoPromptQueue.removeAll { $0.id == checked.id }
        if pendingOMEMOPrompt == nil || pendingOMEMOPrompt?.id == checked.id {
            pendingOMEMOPrompt = checked
        } else {
            omemoPromptQueue.append(checked)
        }
    }

    /// A device's trust changed (here, on the contact page, or by another of
    /// our devices): the question shown leaves if it no longer waits. The
    /// queued ones are checked when their turn comes.
    func recheckOMEMOPrompt(account: BareJID, jid: String) async {
        guard let shown = pendingOMEMOPrompt, shown.account == account, shown.jid == jid.lowercased(),
              await checkedOMEMOPrompt(shown) == nil, pendingOMEMOPrompt?.id == shown.id
        else { return }
        await nextOMEMOPrompt()
    }

    /// Answer the question shown, then show the next. A key that changed
    /// again since it was shown takes no answer: the question stays, with
    /// the new key, and the reason is thrown.
    func answerOMEMOPrompt(_ answer: OMEMOPromptAnswer) async throws {
        guard let prompt = pendingOMEMOPrompt else { return }
        let api = try api()
        let acc = prompt.account.rawValue
        // a changed key's question shows the key claimed, not the one the trust is on
        let shown = prompt.kind == .keyChanged ? "" : prompt.fingerprint
        var taken = true
        switch answer {
        case .verified:
            taken = await api.omemoTrust(acc, jid: prompt.jid, device: prompt.device, state: "trusted", fingerprint: shown)

        case .blind:
            taken = await api.omemoTrust(acc, jid: prompt.jid, device: prompt.device, state: "trusted", blind: true, fingerprint: shown)

        case .declined:
            taken = await api.omemoTrust(acc, jid: prompt.jid, device: prompt.device, state: "untrusted", fingerprint: shown)

        case .acceptKey:
            do {
                try await api.omemoAcceptIdentity(acc, jid: prompt.jid, device: prompt.device, fingerprint: prompt.fingerprint)
            } catch where TackyAPI.isAnotherKey(error) {
                taken = false
            }

        case .later:
            omemoLater.insert(prompt)

        case .comparing:
            break
        }
        if !taken {
            let checked = await checkedOMEMOPrompt(prompt)
            guard pendingOMEMOPrompt?.id == prompt.id else { return }
            if let checked {
                pendingOMEMOPrompt = checked
                throw TackyError.backend(OMEMOChatWords.keyChanged)
            }
        }
        if pendingOMEMOPrompt?.id == prompt.id {
            await nextOMEMOPrompt()
        }
    }

    /// Every question goes: the store locked (the pull after the next unlock asks them again).
    func dropOMEMOPrompts() {
        omemoPromptDrops += 1
        dropOMEMOPrompts { _ in false }
    }

    /// The questions of an account that went.
    func dropOMEMOPrompts(keeping keep: (OMEMOPrompt) -> Bool) {
        omemoPromptQueue.removeAll { !keep($0) }
        if let shown = pendingOMEMOPrompt, !keep(shown) {
            pendingOMEMOPrompt = omemoPromptQueue.isEmpty ? nil : omemoPromptQueue.removeFirst()
        }
    }

    /// Have libtacky tell every device still waiting, for each account.
    func pullOMEMOPrompts(_ accounts: [BareJID]) async {
        guard let api = try? api() else { return }
        for account in accounts {
            await api.omemoPullNewDevices(account.rawValue)
        }
    }

    /// The next queued question that still waits, or none.
    private func nextOMEMOPrompt() async {
        pendingOMEMOPrompt = nil
        let drops = omemoPromptDrops
        while pendingOMEMOPrompt == nil, !omemoPromptQueue.isEmpty {
            let next = omemoPromptQueue.removeFirst()
            guard let checked = await checkedOMEMOPrompt(next), drops == omemoPromptDrops else { continue }
            // One that came in while the list was read is up already; this waits behind it.
            if pendingOMEMOPrompt == nil {
                pendingOMEMOPrompt = checked
            } else {
                omemoPromptQueue.insert(checked, at: 0)
            }
        }
    }

    /// The question as the trust list has it now. A list that cannot be
    /// read leaves the event's word standing, when it carried a key.
    /// A device of the account's own is asked about only while it is
    /// online: it is trusted by comparing, which needs it there; the
    /// rest wait in the devices list, not as a sheet each at every start.
    private func checkedOMEMOPrompt(_ prompt: OMEMOPrompt) async -> OMEMOPrompt? {
        guard let api = try? api() else { return nil }
        guard let rows = try? await api.omemoTrustList(prompt.account.rawValue, jid: prompt.jid) else {
            return prompt.fingerprint.isEmpty ? nil : prompt
        }
        guard var current = prompt.current(in: rows) else { return nil }
        if let row = rows.first(where: { $0.device == current.device && ($0.jid.isEmpty || $0.jid == current.jid) }) {
            let clients = row.label.isEmpty && !row.resource.isEmpty
                ? await DeviceName.clients(api, account: prompt.account.rawValue, jid: prompt.jid) : [:]
            current.name = DeviceName.name(label: row.label, client: clients[row.resource], resource: row.resource)
        }
        if current.kind == .newDevice(own: true), let waiting = try? await api.verifyUndecided(prompt.account.rawValue),
           !waiting.contains(where: { $0.device == current.device && $0.online == true }) {
            return nil
        }
        return current
    }
}
