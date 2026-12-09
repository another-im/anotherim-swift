import SwiftfulRouting
import SwiftUI
import UIKit

/// A key in four columns of 8-hex groups, two where a narrow column or a large text has no room, each column in its
/// own colour, the letters selectable (the sign-in's question about a key, the account's own devices).
struct OMEMOFingerprintView: View {
    let fingerprint: String

    private var groups: [String] {
        stride(from: 0, to: fingerprint.count, by: 8).map { offset in
            let start = fingerprint.index(fingerprint.startIndex, offsetBy: offset)
            let end = fingerprint.index(start, offsetBy: 8)
            return String(fingerprint[start ..< end]).uppercased()
        }
    }

    var body: some View {
        if fingerprint.count == 64, fingerprint.allSatisfy(\.isHexDigit) {
            ViewThatFits(in: .horizontal) {
                VStack(spacing: SharedStyle.Space.x4) {
                    row(0 ..< 4)
                    row(4 ..< 8)
                }
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    ForEach([0 ..< 2, 2 ..< 4, 4 ..< 6, 6 ..< 8], id: \.lowerBound) { range in
                        row(range)
                    }
                }
            }
            .textSelection(.enabled)
        } else if fingerprint.isEmpty {
            Text(String(localized: "Omemo.fingerprint.noKey", defaultValue: "Key not received yet"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        } else {
            Text(String(localized: "Omemo.fingerprint.damaged", defaultValue: "Damaged fingerprint"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
    }

    private func row(_ range: Range<Int>) -> some View {
        HStack(spacing: SharedStyle.Space.x8) {
            ForEach(range, id: \.self) { index in
                Text(groups[index])
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity)
                    .font(SharedStyle.Fonts.subheadline.monospaced().weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Fingerprint.colors[index])
            }
        }
    }
}

/// A key and its caption ("OMEMO fingerprint", "this device", "(inactive)"), copied with spaces by a tap.
struct OMEMOFingerprintButton: View {
    @Environment(\.router) private var router

    let fingerprint: String
    var note: String?

    var body: some View {
        Button(action: copy) {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                OMEMOFingerprintView(fingerprint: OMEMOFingerprint.normalized(fingerprint))
                HStack(spacing: SharedStyle.Space.x8) {
                    Text(String(localized: "Omemo.fingerprint.caption", defaultValue: "OMEMO fingerprint"))
                        .fontWeight(.semibold)
                    if let note, !note.isEmpty {
                        Text(note)
                    }
                }
                .font(SharedStyle.Fonts.caption)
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
        router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: "Omemo.fingerprint.copied", defaultValue: "Fingerprint copied")))
    }
}

/// A device's trust as the system's segmented control: three ways, so a switch would lie about "undecided"; no
/// segment where the devices disagree. It does not move on its own: the trust that comes back says where it is.
struct OMEMOTrustPicker: View {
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
                Text(choice.title).tag(Optional(choice))
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .disabled(!isEnabled)
    }
}

/// One of our own other devices: its published name and number, its key, the trust picker; a compromised one says so
/// and shows the key it claims now, with nothing to change.
struct OMEMODeviceRow: View {
    let device: OMEMODevice
    let isWorking: Bool
    let onPick: (OMEMOTrustChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                Text(device.displayName)
                    .font(device.label.isEmpty ? SharedStyle.Fonts.body : SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(device.label.isEmpty ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                Text(verbatim: "#\(device.id)")
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            OMEMOFingerprintButton(
                fingerprint: device.fingerprint,
                note: device.active ? nil : String(localized: "Omemo.devices.inactive", defaultValue: "(inactive)")
            )
            if device.isSettable {
                OMEMOTrustPicker(selection: device.trust.choice, choices: device.choices, isEnabled: !isWorking, onPick: onPick)
                if !device.hasKey {
                    Text(String(localized: "Omemo.devices.noKeyNote", defaultValue: "This device can be trusted once its key arrives"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            } else {
                Text(device.trust.title)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                if !device.newFingerprintGroups.isEmpty, case .compromised(let newFingerprint) = device.trust {
                    OMEMOFingerprintButton(fingerprint: newFingerprint, note: String(localized: "Omemo.devices.newKey", defaultValue: "the key it claims now"))
                }
            }
        }
        .padding(.vertical, SharedStyle.Space.x6)
    }
}

/// The account page's own keys: this device apart (its name with Rename, its number, its key), then Other devices
/// with Trust new devices automatically, Set all from two devices, and a picker per device. Two sections for a form.
struct OMEMOOwnDevicesView: View {
    @StateObject private var model: OMEMODevicesModel
    @State private var isRenaming = false
    @State private var labelDraft = ""

    init(env: AppEnvironment, owner: BareJID) {
        _model = StateObject(wrappedValue: OMEMODevicesModel.shared(env: env, owner: owner, peer: owner))
    }

    var body: some View {
        KitSection(
            title: String(localized: "Omemo.devices.thisDevice", defaultValue: "This device"),
            note: String(localized: "Omemo.devices.thisDeviceFooter", defaultValue: "Compare this fingerprint with what your contacts see for this device")
        ) {
            thisDeviceRow
                // one row that is always there carries the model's life; a modifier on both sections would run twice
                .task { await model.attach() }
                .onDisappear { model.detach() }
        }
        KitSection(
            title: String(localized: "Omemo.devices.otherDevices", defaultValue: "Other devices"),
            note: String(localized: "Omemo.devices.blindTrustFooter", defaultValue: "Applies to this account. New keys are trusted until you decide otherwise")
        ) {
            KitToggleRow(
                title: String(localized: "Omemo.devices.blindTrust", defaultValue: "Trust new devices automatically"),
                systemImage: "checkmark.shield",
                tint: Color(.systemGreen),
                isOn: Binding(get: { model.blindTrust }, set: { on in Task { await model.setBlindTrust(on) } })
            )
            if model.settableCount >= 2 {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    Text(String(localized: "Omemo.devices.setAll", defaultValue: "Set all"))
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                    OMEMOTrustPicker(selection: model.commonTrust, isEnabled: !model.isLoading) { choice in
                        Task { await model.setAllTrust(choice) }
                    }
                }
                .padding(.vertical, SharedStyle.Space.x6)
            }
            ForEach(model.devices) { device in
                OMEMODeviceRow(device: device, isWorking: model.isLoading) { choice in
                    Task { await model.setTrust(device.id, choice) }
                }
            }
            if model.devices.isEmpty {
                SettingsQuietRow(text: String(localized: "Omemo.devices.ownEmpty", defaultValue: "No other devices yet"))
            }
        }
    }

    private var thisDeviceRow: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                Text(model.ownLabel)
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                if model.ownDeviceID != 0 {
                    Text(verbatim: "#\(model.ownDeviceID)")
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .fixedSize()
                }
                Spacer(minLength: 0)
                Button(String(localized: "Omemo.devices.rename", defaultValue: "Rename")) {
                    labelDraft = model.ownLabel
                    isRenaming = true
                }
                .buttonStyle(.borderless)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .disabled(model.ownFingerprint.isEmpty)
            }
            if model.ownFingerprint.isEmpty {
                Text(String(localized: "Omemo.devices.ownPending", defaultValue: "Gets its key once the account connects"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else {
                OMEMOFingerprintButton(fingerprint: model.ownFingerprint, note: String(localized: "Omemo.devices.thisDeviceNote", defaultValue: "this device"))
            }
        }
        .padding(.vertical, SharedStyle.Space.x6)
        .alert(String(localized: "Omemo.devices.deviceName", defaultValue: "Device name"), isPresented: $isRenaming) {
            TextField(String(localized: "Omemo.devices.deviceName", defaultValue: "Device name"), text: $labelDraft)
            Button(.globalCancel, role: .cancel) {}
            Button(.globalSave) {
                let label = labelDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !label.isEmpty else { return }
                Task { await model.setOwnLabel(label) }
            }
        }
    }
}
