import SwiftUI

/// One question about an OMEMO key (`OMEMOPrompt`): what happened, the account, the contact and the device, the
/// fingerprint to compare, and the answers; Later leaves the device as it is and is remembered. No swipe closes it.
struct OMEMOPromptSheet: View {
    @EnvironmentObject private var env: AppEnvironment
    let prompt: OMEMOPrompt
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            KitForm {
                Section {
                    Text(lead)
                        .font(SharedStyle.Fonts.body)
                        .fixedSize(horizontal: false, vertical: true)
                }

                KitSection(note: prompt.isOwnDevice
                    ? String(localized: "OmemoPrompt.compare.own", defaultValue: "Verify opens a comparison on both devices. Only verify a device that is in your hands")
                    : String(localized: "OmemoPrompt.compare", defaultValue: "Compare it with the fingerprint the device itself shows, side by side or over a call")
                ) {
                    if env.accounts.count > 1 {
                        KitValueRow(title: String(localized: "OmemoPrompt.account", defaultValue: "Account"), value: prompt.account.rawValue)
                    }
                    if !prompt.isOwnDevice {
                        KitValueRow(title: String(localized: "OmemoPrompt.contact", defaultValue: "Contact"), value: prompt.jid)
                    }
                    KitValueRow(title: prompt.name.isEmpty ? String(localized: "OmemoPrompt.device", defaultValue: "Device") : prompt.name, value: "#\(String(prompt.device))")
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
                        Text(String(localized: "Omemo.fingerprint.caption", defaultValue: "OMEMO fingerprint"))
                            .font(SharedStyle.Fonts.body)
                        OMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(prompt.fingerprint))
                    }
                    .padding(.vertical, SharedStyle.Space.x4)
                }

                if let error {
                    Section {
                        KitFormError(text: error)
                    }
                }

                Section {
                    switch prompt.kind {
                    case _ where prompt.isOwnDevice:
                        KitActionRow(title: String(localized: "OwnVerify.verify", defaultValue: "Verify"), isWorking: busy) {
                            verifyOwn()
                        }
                        .disabled(busy)
                        KitActionRow(title: String(localized: "OwnVerify.decline", defaultValue: "Decline"), role: .destructive) {
                            answer(.declined)
                        }
                        .disabled(busy)

                    case .newDevice:
                        KitActionRow(title: String(localized: "OmemoPrompt.verified", defaultValue: "Fingerprints match, trust"), isWorking: busy) {
                            answer(.verified)
                        }
                        KitActionRow(title: String(localized: "OmemoPrompt.blind", defaultValue: "Trust without comparing")) {
                            answer(.blind)
                        }
                        .disabled(busy)
                        KitActionRow(title: String(localized: "OmemoPrompt.decline", defaultValue: "Don't trust"), role: .destructive) {
                            answer(.declined)
                        }
                        .disabled(busy)

                    case .keyChanged:
                        KitActionRow(title: String(localized: "OmemoPrompt.acceptKey", defaultValue: "Accept the new key"), role: .destructive, isWorking: busy) {
                            answer(.acceptKey)
                        }
                    }
                }
            }
            .kitSheetFormBar(title, cancelTitle: String(localized: "OmemoPrompt.later", defaultValue: "Later"), isEnabled: !busy) {
                answer(.later)
            }
        }
        .interactiveDismissDisabled()
        // the next question reuses the sheet: what this one said goes
        .onChange(of: prompt.id) { _, _ in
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
                defaultValue: "A new device has signed in to \(jid). Your messages are not encrypted to it, and it cannot read them, until you verify it. If you did not sign in anywhere new, decline it"
            )

        case .keyChanged where prompt.isOwnDevice:
            return String(
                localized: "OmemoPrompt.lead.keyChanged.own",
                defaultValue: "A device of yours on \(jid) now has a different key. A reinstalled app looks like this, and so does someone else posing as the device. Verify it again, or decline it"
            )

        case .newDevice:
            return String(localized: "OmemoPrompt.lead.contact", defaultValue: "\(jid) has a new device. Your messages are not encrypted to it until you decide")

        case .keyChanged:
            return String(
                localized: "OmemoPrompt.lead.keyChanged",
                defaultValue: "A device of \(jid) now has a different key. A reinstalled app looks like this, and so does someone else posing as the device. Until you accept the new key, the old one is kept"
            )
        }
    }

    /// Our own device: the comparison starts, and this question gives way to its sheet.
    private func verifyOwn() {
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                try await env.ownVerify.start(prompt.account, device: prompt.device)
                try await env.answerOMEMOPrompt(.comparing)
            } catch {
                self.error = XMPPError.from(error).message
            }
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
