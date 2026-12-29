import SwiftfulRouting
import SwiftUI
import UIKit

/// A key in four columns of 8-hex groups, two or one where a narrow column or a large text has no room, each column in its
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
                VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                    ForEach(0 ..< 8, id: \.self) { row($0 ..< $0 + 1) }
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

extension OMEMOOwnStanding {
    var title: String {
        switch self {
        case .verified: String(localized: "OwnVerify.standing.verified", defaultValue: "Verified")
        case .unverified: String(localized: "OwnVerify.standing.unverified", defaultValue: "Not verified")
        case .declined: String(localized: "OwnVerify.standing.declined", defaultValue: "Declined")
        case .keyChanged: String(localized: "OwnVerify.standing.keyChanged", defaultValue: "Key changed")
        }
    }

    var systemImage: String {
        switch self {
        case .verified: "checkmark.shield"
        case .unverified: "shield"
        case .declined: "xmark.shield"
        case .keyChanged: "exclamationmark.shield"
        }
    }

    var tint: Color {
        switch self {
        case .verified: SharedStyle.Colors.Status.green
        case .unverified: SharedStyle.Colors.Text.sub
        case .declined, .keyChanged: SharedStyle.Colors.Status.red
        }
    }
}

/// One of our own other devices: its published name and number, Remove, its key, where it stands, and Verify and Decline.
/// Since libtacky 1.4 an own device is trusted only by comparing (`OwnVerify`): there is nothing to pick.
struct OMEMOOwnDeviceRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let device: OMEMODevice
    let isWorking: Bool
    let onVerify: () -> Void
    let onDecline: () -> Void
    /// nil when there is nothing to take off the account's list
    var onRemove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                Text(device.displayName)
                    .font(device.name.isEmpty ? SharedStyle.Fonts.body : SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(device.name.isEmpty ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                    .lineLimit(1)
                Text(verbatim: "#\(device.id)")
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .fixedSize()
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    removeButton
                }
            }
            OMEMOFingerprintButton(
                fingerprint: device.fingerprint,
                note: device.active ? nil : String(localized: "Omemo.devices.inactive", defaultValue: "(inactive)")
            )
            if case .compromised(let newFingerprint) = device.trust, !newFingerprint.isEmpty {
                OMEMOFingerprintButton(fingerprint: newFingerprint, note: String(localized: "Omemo.devices.newKey", defaultValue: "the key it claims now"))
            }
            HStack(spacing: SharedStyle.Space.x16) {
                Label(device.ownStanding.title, systemImage: device.ownStanding.systemImage)
                    .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                    .foregroundStyle(device.ownStanding.tint)
                Spacer(minLength: 0)
                if device.ownStanding != .declined {
                    Button(String(localized: "OwnVerify.decline", defaultValue: "Decline"), role: .destructive, action: onDecline)
                        .foregroundStyle(SharedStyle.Colors.Status.red)
                }
                if device.canBeVerified {
                    Button(String(localized: "OwnVerify.verify", defaultValue: "Verify"), action: onVerify)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                }
            }
            .font(SharedStyle.Fonts.body)
            .buttonStyle(.borderless)
            .disabled(isWorking)
            if typeSize.isAccessibilitySize {
                removeButton
            }
            if !device.hasKey {
                Text(String(localized: "Omemo.devices.noKeyNote", defaultValue: "This device can be verified once its key arrives"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .padding(.vertical, SharedStyle.Space.x6)
    }

    @ViewBuilder private var removeButton: some View {
        if let onRemove {
            Button(String(localized: "Omemo.devices.remove", defaultValue: "Remove"), role: .destructive, action: onRemove)
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Status.red)
                .buttonStyle(.borderless)
                .disabled(isWorking)
        }
    }
}

/// The account page's own keys: this device apart (its name with Rename, its number, its key), Other devices each
/// with Verify, Decline and Remove, then what happens to new devices: blind trust and automatic trust.
struct OMEMOOwnDevicesView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @StateObject private var model: OMEMODevicesModel
    @State private var isRenaming = false
    @State private var labelDraft = ""
    @State private var declining: OMEMODevice?
    @State private var removing: OMEMODevice?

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
            note: model.errorMessage ?? otherDevicesNote
        ) {
            ForEach(model.devices) { device in
                OMEMOOwnDeviceRow(
                    device: device,
                    isWorking: model.isLoading,
                    onVerify: { verify(device) },
                    onDecline: { declining = device },
                    onRemove: model.canRemove(device) ? { removing = device } : nil
                )
            }
            if model.devices.isEmpty {
                SettingsQuietRow(text: String(localized: "Omemo.devices.ownEmpty", defaultValue: "No other devices yet"))
            }
        }
        .alert(
            String(localized: "OwnVerify.decline.title", defaultValue: "Decline this device?"),
            isPresented: Binding(get: { declining != nil }, set: { if !$0 { declining = nil } }),
            presenting: declining
        ) { device in
            Button(String(localized: "OwnVerify.decline", defaultValue: "Decline"), role: .destructive) {
                Task {
                    guard await !env.ownVerify.decline(model.owner, device: device.id, fingerprint: device.fingerprint) else { return }
                    router.showStatusToast(.warning(title: OMEMOChatWords.keyChanged))
                    await model.refresh()
                }
            }
            Button(.globalCancel, role: .cancel) {}
        } message: { device in
            Text(String(
                localized: "OwnVerify.decline.message",
                defaultValue: "\(device.displayName) #\(String(device.id)) will not get your messages, history or settings. Your contacts who verified you are told"
            ))
        }
        .alert(
            String(localized: "Omemo.devices.remove.title", defaultValue: "Remove this device?"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { device in
            Button(String(localized: "Omemo.devices.remove", defaultValue: "Remove"), role: .destructive) {
                Task {
                    guard await !model.removeOwnDevice(device.id) else { return }
                    router.showStatusToast(.warning(title: String(localized: "Omemo.devices.remove.failed", defaultValue: "The device could not be removed")))
                }
            }
            Button(.globalCancel, role: .cancel) {}
        } message: { device in
            Text(String(
                localized: "Omemo.devices.remove.message",
                defaultValue: "\(device.displayName) #\(String(device.id)) will get no new encrypted messages. If it is still in use, it adds itself back"
            ))
        }
        KitSection(title: String(localized: "Omemo.devices.newDevices", defaultValue: "New devices")) {
            KitToggleRow(
                title: String(localized: "Omemo.devices.blindTrust", defaultValue: "Blind trust new devices automatically"),
                subtitle: String(localized: "Omemo.devices.blindTrust.subtitle", defaultValue: "Off: new devices may miss messages"),
                systemImage: "checkmark.shield",
                tint: Color(.systemGreen),
                isOn: Binding(get: { model.blindTrust }, set: { on in Task { await model.setBlindTrust(on) } })
            )
            KitToggleRow(
                title: String(localized: "Omemo.devices.autoTrust", defaultValue: "Automatic trust"),
                subtitle: String(localized: "Omemo.devices.autoTrust.subtitle", defaultValue: "New devices of verified contacts"),
                systemImage: "person.badge.shield.checkmark",
                tint: Color(.systemGreen),
                isOn: Binding(get: { model.autoTrust }, set: { on in Task { await model.setAutoTrust(on) } })
            )
        }
    }

    private var otherDevicesNote: String {
        model.devices.contains(where: model.canRemove)
            ? String(localized: "Omemo.devices.verifyOrRemoveFooter", defaultValue: "Verify your devices to share history and settings between them, or remove those you no longer use")
            : String(localized: "Omemo.devices.verifyFooter", defaultValue: "Verify your devices to share history and settings between them")
    }

    private func verify(_ device: OMEMODevice) {
        model.errorMessage = nil
        Task {
            do {
                try await env.ownVerify.start(model.owner, device: device.id)
            } catch {
                model.errorMessage = XMPPError.from(error).message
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
