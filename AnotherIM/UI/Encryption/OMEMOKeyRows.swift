import SwiftUI

/// A set of keys' heading: whose they are, and the QR check at its end.
struct OMEMOKeysHeader: View {
    let title: String
    let onVerify: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            Text(title)
                .font(SharedStyle.Fonts.sectionTitle)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onVerify) {
                Image(systemName: "qrcode.viewfinder")
                    .font(SharedStyle.Fonts.glyph)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Omemo.keys.verifyQR", defaultValue: "Verify keys with a QR code"))
            .accessibilityIdentifier("omemo.keys.verify")
        }
        .textCase(nil)
    }
}

/// Someone's keys as a section's rows: the keys in use, the note while none was seen, the unused ones under a
/// fold with "Remove unused keys…", and "Set all keys…" from two keys, each asked first.
struct OMEMOKeyRows: View {
    @ObservedObject var model: OMEMODevicesModel
    let onError: (String) -> Void

    @State private var showsInactive = false
    @State private var confirmsClear = false
    @State private var setAll: OMEMOTrustLevel?

    var body: some View {
        let active = model.devices.filter(\.active)
        let inactive = model.devices.filter { !$0.active }
        let settable = model.devices.filter(\.hasTrustMenu).count
        Group {
            ForEach(active) { row($0) }
            if model.devices.isEmpty {
                Text(String(localized: "Omemo.devices.peerEmpty", defaultValue: "No keys seen for this contact yet"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            if !inactive.isEmpty {
                Button {
                    showsInactive.toggle()
                } label: {
                    KitRow(
                        title: String(localized: "Omemo.devices.inactiveKeys", defaultValue: "Inactive keys"),
                        titleColor: SharedStyle.Colors.Text.sub,
                        leading: { EmptyView() },
                        trailing: {
                            Image(systemName: showsInactive ? "chevron.up" : "chevron.down")
                                .font(SharedStyle.Fonts.footnote.weight(.semibold))
                                .foregroundStyle(Color(.tertiaryLabel))
                        }
                    )
                }
                .buttonStyle(KitRowButtonStyle())
                if showsInactive {
                    ForEach(inactive) { row($0) }
                    Button {
                        confirmsClear = true
                    } label: {
                        KitRow(String(localized: "Omemo.devices.clearInactive", defaultValue: "Remove unused keys…"), titleColor: SharedStyle.Colors.Status.red)
                    }
                    .buttonStyle(KitRowButtonStyle())
                }
            }
            if settable >= 2 {
                KitMenuButton(entries: {
                    OMEMOTrustLevel.allCases.map { level in
                        .item(KitMenuItem(id: level.rawValue, title: level.title, isChecked: model.commonLevel == level) { setAll = level })
                    }
                }, label: {
                    KitRow(String(localized: "Omemo.devices.setAllKeys", defaultValue: "Set all keys…"), titleColor: SharedStyle.Colors.Elements.active)
                })
            }
        }
        .alert(String(localized: "Omemo.devices.clearInactive.title", defaultValue: "Remove unused keys?"), isPresented: $confirmsClear) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Omemo.devices.remove", defaultValue: "Remove"), role: .destructive) {
                Task {
                    do {
                        try await model.forgetInactive()
                    } catch {
                        onError(String(localized: "Omemo.devices.clearInactive.failed", defaultValue: "The inactive devices could not be cleared"))
                    }
                }
            }
        } message: {
            let count = inactive.count
            Text(String(
                localized: "Omemo.devices.clearInactive.message",
                defaultValue: "The keys of \(count) devices no device list names any more are deleted. Those in use add themselves back."
            ))
        }
        .confirmationDialog(
            setAllTitle,
            isPresented: Binding(get: { setAll != nil }, set: { if !$0 { setAll = nil } }),
            titleVisibility: .visible,
            presenting: setAll
        ) { level in
            setAllButtons(level)
        } message: { level in
            if level == .verified {
                Text(String(localized: "Omemo.devices.setAll.verifiedNote", defaultValue: "Verified means you compared each key with the person"))
            }
        }
    }

    private func row(_ device: OMEMODevice) -> some View {
        OMEMOKeyRow(
            device: device,
            onPick: { level in Task { await model.setLevel(device.id, level) } },
            onAccept: { claimed in
                Task {
                    do {
                        try await model.acceptKey(device.id, fingerprint: claimed)
                    } catch {
                        onError(String(localized: "Omemo.devices.acceptKey.failed", defaultValue: "The new key could not be accepted"))
                    }
                }
            }
        )
    }

    /// set, and where some keys were refused, set with those too
    @ViewBuilder private func setAllButtons(_ level: OMEMOTrustLevel) -> some View {
        let all = model.keysToSet(level, withRefused: true)
        let plain = model.keysToSet(level, withRefused: false)
        if !plain.isEmpty {
            Button(String(localized: "Omemo.devices.setAll.set", defaultValue: "Set")) {
                Task { await model.setAllLevel(level, withRefused: false) }
            }
        }
        if all.count > plain.count {
            let refused = all.count - plain.count
            Button(String(localized: "Omemo.devices.setAll.withRefused", defaultValue: "Set, also the \(refused) not trusted")) {
                Task { await model.setAllLevel(level, withRefused: true) }
            }
        }
        Button(String(localized: .globalCancel), role: .cancel) {}
    }

    private var setAllTitle: String {
        let word = setAll?.title ?? ""
        return String(localized: "Omemo.devices.setAll.title", defaultValue: "Set all keys to “\(word)”?")
    }
}

/// One key: its shield, its name with #id and the versions it speaks, when it was seen, the key in colour, and
/// its trust at the end, a menu where it can be set. A key that changed shows the new one with Accept new key.
struct OMEMOKeyRow: View {
    let device: OMEMODevice
    let onPick: (OMEMOTrustLevel) -> Void
    let onAccept: (String) -> Void

    @State private var confirmsAccept = false

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                Image(systemName: device.shieldSymbol)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(device.tone.color)
                    .accessibilityHidden(true)
                Text(device.displayName)
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(device.label.isEmpty ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                trust
            }
            Text(details)
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            if device.hasKey {
                SharedOMEMOKeyGroups(fingerprint: device.fingerprint)
            } else {
                Text(String(localized: "Omemo.devices.keyPending", defaultValue: "Its key has not arrived yet"))
                    .font(SharedStyle.Fonts.footnote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            if case .compromised(let claimed) = device.trust, !claimed.isEmpty {
                newKey(claimed)
            }
        }
        .opacity(device.active ? 1 : SharedStyle.Dim.muted)
        .padding(.vertical, SharedStyle.Space.x4)
    }

    private var details: String {
        (["#\(device.id)"] + [device.modeWord, device.seenText()].compactMap { $0 }).joined(separator: " · ")
    }

    @ViewBuilder private var trust: some View {
        let label = Text(device.trustWord)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .foregroundStyle(device.tone.color)
            .lineLimit(1)
            .fixedSize()
        if device.hasTrustMenu {
            KitMenuButton(entries: {
                OMEMOTrustLevel.allCases.map { level in
                    .item(KitMenuItem(id: level.rawValue, title: level.title, subtitle: level.subtitle, isChecked: device.level == level) {
                        if device.level != level { onPick(level) }
                    })
                }
            }, label: {
                HStack(spacing: SharedStyle.Space.x2) {
                    label
                    Image(systemName: "chevron.up.chevron.down")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(device.tone.color)
                }
            })
            .accessibilityLabel(String(localized: "Omemo.trust.for", defaultValue: "Trust for device \(device.id): \(device.trustWord)"))
        } else {
            label
        }
    }

    private func newKey(_ claimed: String) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            Text(String(localized: "Omemo.devices.newKeyNote", defaultValue: "This device now uses a new key. Check it with the contact before you accept it"))
                .font(SharedStyle.Fonts.footnote)
                .foregroundStyle(SharedStyle.Colors.Status.red)
            SharedOMEMOKeyGroups(fingerprint: claimed)
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) {
                confirmsAccept = true
            }
            .buttonStyle(.borderless)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
        }
        .alert(String(localized: "Omemo.devices.acceptKey.title", defaultValue: "Accept the new key?"), isPresented: $confirmsAccept) {
            Button(String(localized: .globalCancel), role: .cancel) {}
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) { onAccept(claimed) }
        } message: {
            Text(String(localized: "Omemo.devices.acceptKey.message", defaultValue: "Accept only after checking the fingerprint with the contact"))
        }
    }
}
