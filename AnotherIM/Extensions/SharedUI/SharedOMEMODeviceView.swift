import SwiftfulRouting
import SwiftUI

// MARK: - Trust picker

/// OMEMO trust as one segmented control (`TrustPicker.qml`, `aim-trust-picker`).
/// Trust is three-way, so a switch would have to lie about "undecided"; a
/// `nil` selection picks no segment, which is what "Set all" shows when the
/// devices disagree. The control does not move on its own: the trust that
/// comes back (`omemo TrustList`) is what says where it is.
struct SharedOMEMOTrustPicker: View {
    let selection: OMEMOTrustChoice?
    var choices: [OMEMOTrustChoice] = OMEMOTrustChoice.allCases
    let isEnabled: Bool
    let onPick: (OMEMOTrustChoice) -> Void

    var body: some View {
        Picker(
            String(localized: .omemoSecurityIdentitiesTrust),
            selection: Binding<OMEMOTrustChoice?>(
                get: { selection },
                set: { choice in
                    guard let choice, choice != selection else { return }
                    onPick(choice)
                }
            )
        ) {
            ForEach(choices) { choice in
                Text(choice.title)
                    .tag(Optional(choice))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(!isEnabled)
    }
}

// MARK: - Fingerprint

/// A key in its 8-hex groups, tapped to copy it with spaces
/// (`Fingerprint.qml`, `aim-fingerprint`); the caption names it and carries
/// a note ("this device", "(inactive)").
struct SharedOMEMOFingerprintButton: View {
    @Environment(\.router) private var router

    let fingerprint: String
    var note: String?

    var body: some View {
        Button {
            copy()
        } label: {
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
                SharedOMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(fingerprint))

                HStack(spacing: SharedStyle.Spacing.halfBig) {
                    Text(String(localized: "Omemo.fingerprint.caption", defaultValue: "OMEMO fingerprint"))
                        .font(SharedStyle.Fonts.sub1)
                        .fontWeight(.semibold)

                    if let note, !note.isEmpty {
                        Text(note)
                            .font(SharedStyle.Fonts.sub1)
                    }
                }
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Omemo.fingerprint.copy", defaultValue: "Copy the fingerprint"))
    }

    private func copy() {
        let spaced = OMEMOFingerprint.spaced(fingerprint)
        guard !spaced.isEmpty else { return }
        UIPasteboard.general.string = spaced
        router.showStatusToast(.normal(
            iconName: "document.on.document",
            title: String(localized: "Omemo.fingerprint.copied", defaultValue: "Fingerprint copied")
        ))
    }
}

// MARK: - One device

/// One device of a trust list (`TrustList.qml`'s delegate): its published
/// name and id, the fingerprint, and the picker -- or, for a compromised
/// device, the notice and the key it claims now, with nothing to change:
/// the backend pins it.
struct SharedOMEMODeviceView: View {
    let device: OMEMODevice
    let isWorking: Bool
    let onPick: (OMEMOTrustChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Spacing.halfBig) {
                Text(device.displayName)
                    .font(device.label.isEmpty ? SharedStyle.Fonts.body2 : SharedStyle.Fonts.body2semibold)
                    .foregroundStyle(device.label.isEmpty ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                    .lineLimit(1)

                Text("#\(String(device.id))")
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .fixedSize()

                Spacer(minLength: 0)
            }

            SharedOMEMOFingerprintButton(
                fingerprint: device.fingerprint,
                note: device.active ? nil : String(localized: "Omemo.devices.inactive", defaultValue: "(inactive)")
            )

            if device.isSettable {
                SharedOMEMOTrustPicker(
                    selection: device.trust.choice,
                    choices: device.choices,
                    isEnabled: !isWorking,
                    onPick: onPick
                )

                if !device.hasKey {
                    Text(String(
                        localized: "Omemo.devices.noKeyNote",
                        defaultValue: "This device can be trusted once its key arrives."
                    ))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } else {
                Text(device.trust.title)
                    .font(SharedStyle.Fonts.body3semibold)
                    .foregroundStyle(SharedStyle.Colors.Status.red)

                if !device.newFingerprintGroups.isEmpty, case .compromised(let newFingerprint) = device.trust {
                    SharedOMEMOFingerprintButton(
                        fingerprint: newFingerprint,
                        note: String(localized: "Omemo.devices.newKey", defaultValue: "the key it claims now")
                    )
                }
            }
        }
        .padding(.vertical, SharedStyle.Padding.small)
    }
}

// MARK: - "Set all"

/// The row above the devices once more than one can be set: one picker
/// that sends a `trust` per changeable device.
struct SharedOMEMOSetAllView: View {
    let selection: OMEMOTrustChoice?
    let isWorking: Bool
    let onPick: (OMEMOTrustChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            Text(String(localized: "Omemo.devices.setAll", defaultValue: "Set all"))
                .font(SharedStyle.Fonts.body3semibold)
                .foregroundStyle(SharedStyle.Colors.Text.sub)

            SharedOMEMOTrustPicker(selection: selection, isEnabled: !isWorking, onPick: onPick)
        }
        .padding(.vertical, SharedStyle.Padding.small)
    }
}

// MARK: - A contact's devices

/// A contact's OMEMO devices with a trust picker each, as the contact page
/// embeds them: one list row holding "Set all" (from two changeable
/// devices), the devices, or the note that no keys were seen yet. It reads
/// through the pair's shared `OMEMODevicesModel`, attached while on screen.
struct SharedOMEMODeviceListView: View {
    @StateObject private var model: OMEMODevicesModel

    init(env: AppEnvironment, owner: BareJID, peer: BareJID) {
        _model = StateObject(wrappedValue: OMEMODevicesModel.shared(env: env, owner: owner, peer: peer))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.default) {
            if model.settableCount >= 2 {
                SharedOMEMOSetAllView(
                    selection: model.commonTrust,
                    isWorking: model.isLoading,
                    onPick: { choice in
                        Task { await model.setAllTrust(choice) }
                    }
                )
                Divider()
            }

            ForEach(Array(model.devices.enumerated()), id: \.element.id) { entry in
                if entry.offset > 0 {
                    Divider()
                }
                SharedOMEMODeviceView(
                    device: entry.element,
                    isWorking: model.isLoading,
                    onPick: { choice in
                        Task { await model.setTrust(entry.element.id, choice) }
                    }
                )
            }

            if model.devices.isEmpty {
                Text(emptyNote)
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .task {
            await model.attach()
        }
        .onDisappear {
            model.detach()
        }
    }

    private var emptyNote: String {
        if model.isOwn {
            return String(localized: "Omemo.devices.ownEmpty", defaultValue: "No other devices yet.")
        }
        return String(localized: "Omemo.devices.peerEmpty", defaultValue: "No keys seen for this contact yet.")
    }
}

// MARK: - The account's own devices

/// The account page's view of its own keys (`aim-trust-list` with `own`):
/// this device apart -- its name with Rename (`omemo set_device_label`), its
/// id and its fingerprint -- then "Other devices" with the account's "Trust
/// new devices automatically" switch and a picker per device; this device
/// is left out of that list. Two sections, for a `Form` or a `List`.
struct SharedOMEMOOwnDevicesView: View {
    @StateObject private var model: OMEMODevicesModel
    @State private var isRenaming = false
    @State private var labelDraft = ""

    init(env: AppEnvironment, owner: BareJID) {
        _model = StateObject(wrappedValue: OMEMODevicesModel.shared(env: env, owner: owner, peer: owner))
    }

    var body: some View {
        Section {
            thisDeviceRow
                // One row that is always there carries the model's lifecycle;
                // a modifier on the whole `Group` would run once per section.
                .task {
                    await model.attach()
                }
                .onDisappear {
                    model.detach()
                }
        } header: {
            Text(String(localized: "Omemo.devices.thisDevice", defaultValue: "This device"))
        } footer: {
            Text(String(
                localized: "Omemo.devices.thisDeviceFooter",
                defaultValue: "Compare this fingerprint with what your contacts see for this device."
            ))
        }

        Section {
            SharedListAttributedRow(
                leadingItem: {
                    SharedSettingsItemSystemIcon(iconName: "checkmark.shield")
                },
                title: String(localized: "Omemo.devices.blindTrust", defaultValue: "Trust new devices automatically"),
                trailingItem: {
                    Toggle("", isOn: blindTrustBinding)
                        .labelsHidden()
                        .tint(SharedStyle.Colors.Elements.active)
                }
            )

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
                Text(String(localized: "Omemo.devices.ownEmpty", defaultValue: "No other devices yet."))
                    .font(SharedStyle.Fonts.body3)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        } header: {
            Text(String(localized: "Omemo.devices.otherDevices", defaultValue: "Other devices"))
        } footer: {
            Text(String(
                localized: "Omemo.devices.blindTrustFooter",
                defaultValue: "Applies to this account. New keys are trusted until you decide otherwise."
            ))
        }
    }

    private var thisDeviceRow: some View {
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

                Button {
                    labelDraft = model.ownLabel
                    isRenaming = true
                } label: {
                    Text(String(localized: "Omemo.devices.rename", defaultValue: "Rename"))
                        .font(SharedStyle.Fonts.body3semibold)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
                .buttonStyle(.plain)
                .disabled(model.ownFingerprint.isEmpty)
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
        .alert(
            String(localized: "Omemo.devices.deviceName", defaultValue: "Device name"),
            isPresented: $isRenaming
        ) {
            TextField(
                String(localized: "Omemo.devices.deviceName", defaultValue: "Device name"),
                text: $labelDraft
            )
            Button(.globalCancel, role: .cancel) {}
            Button(.globalSave) {
                let label = labelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { return }
                Task { await model.setOwnLabel(label) }
            }
        }
    }

    private var blindTrustBinding: Binding<Bool> {
        Binding(
            get: { model.blindTrust },
            set: { enabled in
                Task { await model.setBlindTrust(enabled) }
            }
        )
    }
}
