import SwiftfulRouting
import SwiftUI

/// Whose OMEMO keys a page shows: a contact's devices, or every member's
/// of a group.
enum EncryptionPageSubject {
    case contact(owner: BareJID, peer: BareJID)
    case room(RoomViewModel)
}

/// The keys page for `subject`, wherever it is opened.
struct EncryptionPage: View {
    let subject: EncryptionPageSubject
    let env: AppEnvironment

    var body: some View {
        switch subject {
        case let .contact(owner, peer):
            ChatOMEMOSecuritySheet(env: env, owner: owner, peer: peer)

        case let .room(room):
            RoomEncryptionScreen(room: room)
        }
    }
}

extension AnyRouter {
    /// The keys, as the next page of the container the opener is in, with
    /// Back to it: pushed in the modal `modal` (the contact's page on a
    /// phone's sheet, or in the window's modal), else on this router's
    /// stack -- the wide window's info panel, or the chat's. Never a sheet
    /// or a window of its own (the user, 2026-11-12).
    @MainActor
    func showEncryption(_ subject: EncryptionPageSubject, env: AppEnvironment, in modal: SharedModal?) {
        if let modal {
            showModal(in: modal) { EncryptionPage(subject: subject, env: env) }
        } else {
            showScreen(.push) { _ in EncryptionPage(subject: subject, env: env) }
        }
    }
}

/// The per-chat encryption page (porting guide §F1 and §F2): the switch
/// that says whether messages to `peer` are encrypted, the peer's devices
/// with a three-way trust picker each ("Set all" from two changeable
/// devices, a compromised device locked and labelled), every fingerprint
/// copied by a tap, and this device's own fingerprint to compare with what
/// the contact sees.
///
/// Everything is read through the pair's shared `OMEMODevicesModel`, which
/// asks `omemo trust_list` / `is_enabled` / `blind_trust` / `own_fingerprint` /
/// `device_id`, re-reads on `omemo TrustList`, `TrustChanged`,
/// `FingerprintChanged` and on the account becoming `ready`, and has the
/// backend repeat its state (`omemo pull`) when the page attaches.
///
/// Opened through `AnyRouter.showEncryption(_:in:)`, the next page of
/// whatever the contact's page or the chat is in.
struct ChatOMEMOSecuritySheet: View {
    @StateObject private var model: OMEMODevicesModel

    init(env: AppEnvironment, owner: BareJID, peer: BareJID) {
        _model = StateObject(wrappedValue: OMEMODevicesModel.shared(env: env, owner: owner, peer: peer))
    }

    var body: some View {
        List {
            encryptionSection
            devicesSection
            thisDeviceSection
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedPageBar(title: String(localized: .omemoSecurityTitle), subtitle: model.peer.rawValue)
        .task {
            await model.attach()
        }
        .onDisappear {
            model.detach()
        }
        .alert(
            String(localized: .globalError),
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    // MARK: - The switch (§F2)

    private var encryptionSection: some View {
        Section {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: model.isEnabled == true ? "lock.fill" : "lock.open")
                },
                title: String(localized: "Omemo.chat.encrypt", defaultValue: "Encrypt messages"),
                trailingItem: {
                    if let isEnabled = model.isEnabled {
                        // A switch on the Mac too, as the other settings'
                        // (MacIdiomControls), wherever the page is shown.
                        Toggle("", isOn: enabledBinding(isEnabled))
                            .toggleStyle(.switch)
                            .labelsHidden()
                            .tint(SharedStyle.Colors.Elements.active)
                    } else {
                        // Drawn only once the state is known, as the Qt padlock is.
                        ProgressView()
                    }
                }
            )
        } footer: {
            Text(String(
                localized: "Omemo.chat.encryptFooter",
                defaultValue: "Messages to this contact are end-to-end encrypted with OMEMO for the devices you trust. Turning it off sends them in plain text."
            ))
        }
    }

    private func enabledBinding(_ current: Bool) -> Binding<Bool> {
        Binding(
            get: { model.isEnabled ?? current },
            set: { enabled in
                Task { await model.setEnabled(enabled) }
            }
        )
    }

    // MARK: - The peer's devices (§F1)

    private var devicesSection: some View {
        Section {
            if model.settableCount >= 2 {
                SharedOMEMOSetAllView(
                    selection: model.commonTrust,
                    isWorking: model.isLoading,
                    onPick: { choice in
                        Task { await model.setAllTrust(choice) }
                    }
                )
            }

            ForEach(model.devices) { device in
                SharedOMEMODeviceView(
                    device: device,
                    isWorking: model.isLoading,
                    onPick: { choice in
                        Task { await model.setTrust(device.id, choice) }
                    }
                )
            }

            if model.devices.isEmpty {
                Text(String(localized: "Omemo.devices.peerEmpty", defaultValue: "No keys seen for this contact yet."))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else if !model.isOwn {
                Button(role: .destructive) {
                    Task { await model.resetSessions() }
                } label: {
                    Label(String(localized: .omemoSecurityActionsReset), systemImage: "arrow.down.left.arrow.up.right")
                }
                .disabled(model.isLoading)
            }
        } header: {
            Text(.omemoSecurityIdentitiesSection)
        } footer: {
            Text(String(
                localized: "Omemo.devices.peerFooter",
                defaultValue: "Compare a fingerprint with the one shown on your contact's device before you trust it. A device whose key changed is locked until the contact's new key is checked."
            ))
        }
    }

    // MARK: - This device

    private var thisDeviceSection: some View {
        Section {
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Spacing.halfBig) {
                    Text(model.ownLabel)
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)

                    if model.ownDeviceID != 0 {
                        Text("#\(String(model.ownDeviceID))")
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .fixedSize()
                    }

                    Spacer(minLength: 0)

                    Text(.securityDevicesCurrent)
                        .font(SharedStyle.Fonts.body4)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }

                if model.ownFingerprint.isEmpty {
                    Text(String(
                        localized: "Omemo.devices.ownPending",
                        defaultValue: "This device gets its key once the account has connected."
                    ))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                } else {
                    SharedOMEMOFingerprintButton(
                        fingerprint: model.ownFingerprint,
                        note: String(localized: "Omemo.devices.thisDeviceNote", defaultValue: "this device")
                    )
                }
            }
            .padding(.vertical, SharedStyle.Padding.small)
        } header: {
            Text(String(localized: "Omemo.devices.thisDevice", defaultValue: "This device"))
        } footer: {
            Text(String(
                localized: "Omemo.devices.thisDeviceFooter",
                defaultValue: "Compare this fingerprint with what your contacts see for this device."
            ))
        }
    }
}
