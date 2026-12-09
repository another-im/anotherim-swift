import SwiftfulRouting
import SwiftUI
import UIKit

/// How a chat's next message goes out, at the top of a keys page: the padlock green while it is encrypted, orange
/// while not, the verdict and why.
struct OMEMOStateRow: View {
    let isOn: Bool
    let title: String
    var reason: String?

    var body: some View {
        HStack(alignment: .top, spacing: SharedStyle.Space.x12) {
            KitIconTile(systemImage: isOn ? "lock" : "lock.open", tint: isOn ? Color(.systemGreen) : Color(.systemOrange))
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(title)
                    .font(SharedStyle.Fonts.body.weight(.semibold))
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                if let reason, !reason.isEmpty {
                    Text(reason)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, SharedStyle.Space.x4)
        .accessibilityElement(children: .combine)
    }
}

/// A key as the keys page draws it (web's fingerprint.ts, `compact colored`): its 8-hex groups in lower case in equal
/// columns, so two keys compare down as well as across, each group in a hue from its first byte, the same on every
/// device that shows the key. A tap copies it, spaced.
struct OMEMOKeyGroups: View {
    @Environment(\.router) private var router
    @Environment(\.colorScheme) private var colorScheme

    let fingerprint: String

    var body: some View {
        let groups = OMEMOFingerprint.groups(fingerprint).map { $0.lowercased() }
        Button(action: copy) {
            // four groups a line; two where a narrow column or a large text has no room for four
            ViewThatFits(in: .horizontal) {
                grid(groups, columns: 4)
                grid(groups, columns: 2)
            }
            .font(SharedStyle.Fonts.subheadline.monospaced())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Omemo.fingerprint.copy", defaultValue: "Copy the fingerprint"))
    }

    private func grid(_ groups: [String], columns: Int) -> some View {
        Grid(alignment: .leading, horizontalSpacing: SharedStyle.Space.x8, verticalSpacing: SharedStyle.Space.x2) {
            ForEach(Array(stride(from: 0, to: groups.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(start ..< min(start + columns, groups.count), id: \.self) { index in
                        Text(groups[index])
                            .foregroundStyle(color(groups[index]))
                            .lineLimit(1)
                            .fixedSize()
                    }
                }
            }
        }
    }

    /// the group's hue from its first byte (web's `groupHue`), at a lightness that reads in either theme
    private func color(_ group: String) -> Color {
        let byte = Int(group.prefix(2), radix: 16) ?? 0
        let dark = colorScheme == .dark
        return Color(hue: Double(byte) / 255, saturation: dark ? 0.45 : 0.75, brightness: dark ? 0.95 : 0.62)
    }

    private func copy() {
        let spaced = OMEMOFingerprint.spaced(fingerprint).lowercased()
        guard !spaced.isEmpty else { return }
        UIPasteboard.general.string = spaced
        router.showStatusToast(.normal(iconName: "document.on.document", title: String(localized: "Omemo.fingerprint.copied", defaultValue: "Fingerprint copied")))
    }
}

extension OMEMOTrustTone {
    var color: Color {
        switch self {
        case .good: SharedStyle.Colors.Status.green
        case .plain: SharedStyle.Colors.Text.sub
        case .pending: SharedStyle.Colors.Status.orange
        case .bad: SharedStyle.Colors.Status.red
        }
    }
}

/// One key (web's trust-list.ts `#row`): its shield; its name, #id and the versions it speaks, when it was last seen,
/// the key in colour; its trust at the trailing edge, a menu of Verified, Accepted and Not trusted where it can be
/// set. A key that changed says so and shows the one it claims now, with Accept new key behind a question.
struct OMEMOKeyRow: View {
    let device: OMEMODevice
    let onPick: (OMEMOTrustLevel) -> Void
    let onAccept: (String) -> Void
    @State private var confirmsAccept = false

    var body: some View {
        HStack(alignment: .top, spacing: SharedStyle.Space.x12) {
            Image(systemName: device.shieldSymbol)
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .foregroundStyle(device.tone.color)
                .frame(minWidth: SharedStyle.Fonts.element(SharedStyle.Size.tile))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                        nameLine
                        Spacer(minLength: SharedStyle.Space.x4)
                        trust
                    }
                    VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                        nameLine
                        trust
                    }
                }
                Text(device.seenText())
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if device.hasKey {
                    OMEMOKeyGroups(fingerprint: device.fingerprint)
                } else {
                    Text(String(localized: "Omemo.devices.keyPending", defaultValue: "Its key has not arrived yet"))
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                if case .compromised(let claimed) = device.trust, !claimed.isEmpty {
                    newKey(claimed)
                }
            }
        }
        .opacity(device.active ? 1 : 0.6)
        .padding(.vertical, SharedStyle.Space.x4)
        .accessibilityElement(children: .contain)
    }

    private var nameLine: some View {
        (Text(device.displayName)
            .font(SharedStyle.Fonts.body.weight(.semibold))
            .foregroundStyle(device.label.isEmpty ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
            + Text(verbatim: "  #\(device.id)")
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            + Text(verbatim: device.modeWord.map { " · \($0)" } ?? "")
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Text.sub))
            .lineLimit(2)
    }

    /// the word and its shield: a menu on a key that can be set, else plain
    @ViewBuilder private var trust: some View {
        let label = HStack(spacing: SharedStyle.Space.x4) {
            Text(device.trustWord)
            Image(systemName: device.shieldSymbol)
                .accessibilityHidden(true)
        }
        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
        .foregroundStyle(device.tone.color)
        .lineLimit(1)
        .fixedSize()
        if device.hasTrustMenu {
            Menu {
                OMEMOTrustMenu(current: device.level, onPick: onPick)
            } label: {
                label
                    .frame(minHeight: SharedStyle.Size.hitTarget - SharedStyle.Space.x12)
            }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .accessibilityLabel(String(localized: "Omemo.trust.for", defaultValue: "Trust for device \(device.id): \(device.trustWord)"))
        } else {
            label
        }
    }

    private func newKey(_ claimed: String) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x6) {
            Text(String(localized: "Omemo.devices.newKeyNote", defaultValue: "This device now uses a new key. Check it with the contact before you accept it"))
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Status.red)
            OMEMOKeyGroups(fingerprint: claimed)
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) {
                confirmsAccept = true
            }
            .buttonStyle(.borderless)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .foregroundStyle(SharedStyle.Colors.Elements.active)
        }
        .alert(String(localized: "Omemo.devices.acceptKey.title", defaultValue: "Accept the new key?"), isPresented: $confirmsAccept) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) { onAccept(claimed) }
        } message: {
            Text(String(localized: "Omemo.devices.acceptKey.message", defaultValue: "Accept only after checking the fingerprint with the contact"))
        }
    }
}

/// The trust menu's three entries, the one in force ticked.
struct OMEMOTrustMenu: View {
    let current: OMEMOTrustLevel?
    let onPick: (OMEMOTrustLevel) -> Void

    var body: some View {
        ForEach(OMEMOTrustLevel.allCases) { level in
            Toggle(isOn: Binding(
                get: { current == level },
                set: { _ in if current != level { onPick(level) } }
            )) {
                Label {
                    Text(level.title)
                    if let subtitle = level.subtitle {
                        Text(subtitle)
                    }
                } icon: {
                    Image(systemName: level.systemImage)
                }
            }
        }
    }
}

/// Someone's keys as rows of a section (web's `aim-trust-list`): the active ones, a line while none was seen, the
/// inactive ones under a fold closed each time, and at the foot Remove unused keys… and Set all keys… (from two
/// keys), each asked first.
struct OMEMOTrustList: View {
    @ObservedObject var model: OMEMODevicesModel
    let onError: (String) -> Void
    @State private var showsInactive = false
    @State private var confirmsClear = false
    @State private var setAll: OMEMOTrustLevel?

    var body: some View {
        let active = model.devices.filter(\.active)
        let inactive = model.devices.filter { !$0.active }
        ForEach(active) { device in
            row(device)
        }
        if model.devices.isEmpty {
            SettingsQuietRow(text: String(localized: "Omemo.devices.peerEmpty", defaultValue: "No keys seen for this contact yet"))
        }
        if !inactive.isEmpty {
            DisclosureGroup(isExpanded: $showsInactive) {
                ForEach(inactive) { device in
                    row(device)
                }
            } label: {
                Text(String(localized: "Omemo.devices.inactiveKeys", defaultValue: "Inactive keys"))
                    .font(SharedStyle.Fonts.body)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        if !inactive.isEmpty {
            KitActionRow(title: String(localized: "Omemo.devices.clearInactive", defaultValue: "Remove unused keys…"), systemImage: "trash", role: .destructive) {
                confirmsClear = true
            }
            .alert(String(localized: "Omemo.devices.clearInactive.title", defaultValue: "Remove unused keys?"), isPresented: $confirmsClear) {
                Button(.globalCancel, role: .cancel) {}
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
                Text(String(
                    localized: "Omemo.devices.clearInactive.message",
                    defaultValue: "The keys of \(inactive.count) devices no device list names any more are deleted. Those in use add themselves back."
                ))
            }
        }
        if model.devices.filter(\.hasTrustMenu).count >= 2 {
            Menu {
                OMEMOTrustMenu(current: model.commonLevel) { setAll = $0 }
            } label: {
                KitRow(String(localized: "Omemo.devices.setAllKeys", defaultValue: "Set all keys…"), systemImage: "checkmark.shield", tint: Color(.systemGreen))
            }
            .buttonStyle(.plain)
            .confirmationDialog(setAllTitle, isPresented: setAllShown, titleVisibility: .visible, presenting: setAll) { level in
                setAllButtons(level)
            } message: { level in
                if level == .verified {
                    Text(String(localized: "Omemo.devices.setAll.verifiedNote", defaultValue: "Verified means you compared each key with the person"))
                }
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

    /// Set, and where some keys were refused, Set with those too (web's `#setAll`)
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
        Button(.globalCancel, role: .cancel) {}
    }

    private var setAllTitle: String {
        let word = setAll?.title ?? ""
        return String(localized: "Omemo.devices.setAll.title", defaultValue: "Set all keys to “\(word)”?")
    }

    private var setAllShown: Binding<Bool> {
        Binding(get: { setAll != nil }, set: { if !$0 { setAll = nil } })
    }
}
