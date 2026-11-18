import SwiftUI

/// What libtacky asks the user about OMEMO keys, app-wide.
///
/// `omemo NewDevice`: a device whose key came in and that nothing is
/// encrypted to until the user decides -- blind trust is off, or a device of
/// that JID is verified, so blind trust does not take it -- a contact's, or
/// one of our own account's. Answered with `omemo trust`: trusted (the user
/// compared the key: verified), trusted with `blind` (taken unchecked, as
/// blind trust would have), or untrusted. The event is sent once per device;
/// what waited while the app was not listening is told again by `omemo pull`
/// with `NewDevice`, sent per account once the store is open.
///
/// `omemo FingerprintChanged`: a device's identity key changed. When the
/// change waits for the user (the trust list's `new_fingerprint`: a device
/// now `compromised`, or a trusted or untrusted one that keeps its trust on
/// the old key), `omemo accept_identity` takes the new key -- only if it is
/// still the one shown. The same event follows a change blind trust took by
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

    var id: String { "\(account.rawValue)|\(jid)|\(device)" }

    var isOwnDevice: Bool {
        kind == .newDevice(own: true)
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

/// The user's word on a new device (`.later` for either kind leaves it as it is).
enum OMEMOPromptAnswer: Equatable, Sendable {
    case verified
    case blind
    case declined
    case acceptKey
    case later
}

// MARK: - The queue

extension AppEnvironment {
    /// Queue a question an `omemo` event asks, once the trust list says it
    /// still waits. A newer one about the same device replaces the older
    /// (a key changed after the device was announced shows the new key).
    func noteOMEMOPrompt(_ prompt: OMEMOPrompt) async {
        guard let checked = await checkedOMEMOPrompt(prompt) else { return }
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

    /// Answer the question shown, then show the next. Trust is a notify
    /// (its outcome comes back as `omemo TrustList`); accepting a key is a
    /// request, and its refusal -- the key changed again since it was
    /// shown -- is thrown with the question left up.
    func answerOMEMOPrompt(_ answer: OMEMOPromptAnswer) async throws {
        guard let prompt = pendingOMEMOPrompt else { return }
        let api = try api()
        let acc = prompt.account.rawValue
        switch answer {
        case .verified:
            await api.omemoTrust(acc, jid: prompt.jid, device: prompt.device, state: OMEMOTrustChoice.trusted.rawValue)

        case .blind:
            await api.omemoTrust(acc, jid: prompt.jid, device: prompt.device, state: OMEMOTrustChoice.trusted.rawValue, blind: true)

        case .declined:
            await api.omemoTrust(acc, jid: prompt.jid, device: prompt.device, state: OMEMOTrustChoice.untrusted.rawValue)

        case .acceptKey:
            try await api.omemoAcceptIdentity(acc, jid: prompt.jid, device: prompt.device, fingerprint: prompt.fingerprint)

        case .later:
            break
        }
        if pendingOMEMOPrompt?.id == prompt.id {
            await nextOMEMOPrompt()
        }
    }

    /// Every question goes: the store locked (the pull after the next
    /// unlock asks them again), or an account went.
    func dropOMEMOPrompts(keeping keep: (OMEMOPrompt) -> Bool = { _ in false }) {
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
        while pendingOMEMOPrompt == nil, !omemoPromptQueue.isEmpty {
            let next = omemoPromptQueue.removeFirst()
            guard let checked = await checkedOMEMOPrompt(next) else { continue }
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
    private func checkedOMEMOPrompt(_ prompt: OMEMOPrompt) async -> OMEMOPrompt? {
        guard let api = try? api() else { return nil }
        guard let rows = try? await api.omemoTrustList(prompt.account.rawValue, jid: prompt.jid) else {
            return prompt.fingerprint.isEmpty ? nil : prompt
        }
        return prompt.current(in: rows)
    }
}

// MARK: - The sheet

/// One question about a key, with the fingerprint to compare and the
/// answers; "Later" leaves the device as it is. No swipe closes it.
struct OMEMOPromptSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    let prompt: OMEMOPrompt
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                SharedSection {
                    Text(lead)
                        .font(SharedStyle.Fonts.subheadline)
                        .fixedSize(horizontal: false, vertical: true)
                }

                SharedSection {
                    if env.accounts.count > 1 {
                        row(String(localized: "OmemoPrompt.account", defaultValue: "Account"), prompt.account.rawValue)
                    }
                    if !prompt.isOwnDevice {
                        row(String(localized: "OmemoPrompt.contact", defaultValue: "Contact"), prompt.jid)
                    }
                    row(String(localized: "OmemoPrompt.device", defaultValue: "Device"), "#\(String(prompt.device))")
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                        Text(String(localized: "Omemo.fingerprint.caption", defaultValue: "OMEMO fingerprint"))
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                        SharedOMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(prompt.fingerprint))
                    }
                } footer: {
                    Text(String(
                        localized: "OmemoPrompt.compare",
                        defaultValue: "Compare it with the fingerprint the device itself shows, side by side or over a call."
                    ))
                }

                if let error {
                    SharedSection {
                        Text(error)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    }
                }

                SharedSection {
                    switch prompt.kind {
                    case .newDevice:
                        Button {
                            answer(.verified)
                        } label: {
                            Text(String(localized: "OmemoPrompt.verified", defaultValue: "Fingerprints match, trust"))
                        }
                        .disabled(busy)
                        Button {
                            answer(.blind)
                        } label: {
                            Text(String(localized: "OmemoPrompt.blind", defaultValue: "Trust without comparing"))
                        }
                        .disabled(busy)
                        Button(role: .destructive) {
                            answer(.declined)
                        } label: {
                            Text(String(localized: "OmemoPrompt.decline", defaultValue: "Don't trust"))
                        }
                        .disabled(busy)

                    case .keyChanged:
                        Button(role: .destructive) {
                            answer(.acceptKey)
                        } label: {
                            Text(String(localized: "OmemoPrompt.acceptKey", defaultValue: "Accept the new key"))
                        }
                        .disabled(busy)
                    }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "OmemoPrompt.later", defaultValue: "Later")) {
                        answer(.later)
                    }
                    .disabled(busy)
                }
            }
        }
        .interactiveDismissDisabled()
        // The next question reuses the sheet: what this one said goes.
        .onChange(of: prompt) { _, _ in
            error = nil
        }
    }

    private var title: String {
        switch prompt.kind {
        case .newDevice(own: true): String(localized: "OmemoPrompt.title.own", defaultValue: "New device on your account")
        case .newDevice: String(localized: "OmemoPrompt.title.contact", defaultValue: "New device")
        case .keyChanged: String(localized: "OmemoPrompt.title.keyChanged", defaultValue: "Key changed")
        }
    }

    private var lead: String {
        let jid = prompt.jid
        switch prompt.kind {
        case .newDevice(own: true):
            return String(
                localized: "OmemoPrompt.lead.own",
                defaultValue: "A new device has signed in to \(jid). Your messages are not encrypted to it, and it cannot read them, until you trust it. If you did not sign in anywhere new, do not trust it."
            )

        case .newDevice:
            return String(
                localized: "OmemoPrompt.lead.contact",
                defaultValue: "\(jid) has a new device. Your messages are not encrypted to it until you decide."
            )

        case .keyChanged:
            return String(
                localized: "OmemoPrompt.lead.keyChanged",
                defaultValue: "A device of \(jid) now has a different key. A reinstalled app looks like this, and so does someone else posing as the device. Until you accept the new key, the old one is kept."
            )
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Spacer()
            Text(value)
                .font(SharedStyle.Fonts.subheadline)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
    }

    private func answer(_ answer: OMEMOPromptAnswer) {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await env.answerOMEMOPrompt(answer)
            } catch {
                self.error = XMPPError.from(error).message
            }
        }
    }
}
