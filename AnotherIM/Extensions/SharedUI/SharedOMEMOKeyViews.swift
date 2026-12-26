import SwiftfulRouting
import SwiftUI
import UIKit

// MARK: - A key in colour

/// A key as the OMEMO keys window draws it (anotherim-js fingerprint.ts,
/// `compact colored`): its 8-hex groups in lower case, in equal columns (four, fewer where they do not fit) so
/// two keys compare down as well as across, each group in its own hue taken
/// from its first byte -- the same colours on every device that shows the
/// key. A tap copies it, spaced.
struct SharedOMEMOKeyGroups: View {
    @Environment(\.router) private var router
    @Environment(\.colorScheme) private var colorScheme

    let fingerprint: String

    var body: some View {
        let groups = OMEMOFingerprint.groups(fingerprint).map { $0.lowercased() }
        Button(action: copy) {
            ViewThatFits(in: .horizontal) {
                grid(groups, columns: 4)
                grid(groups, columns: 2)
                grid(groups, columns: 1)
            }
            .font(SharedStyle.Fonts.subheadline.monospaced())
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Omemo.fingerprint.copy", defaultValue: "Copy the fingerprint"))
    }

    private func grid(_ groups: [String], columns: Int) -> some View {
        Grid(alignment: .leading, horizontalSpacing: SharedStyle.Space.x8, verticalSpacing: 2) {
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

    /// The group's hue from its first byte (fingerprint.ts `groupHue`), at a
    /// lightness that reads on the card in either appearance.
    private func color(_ group: String) -> Color {
        let byte = Int(group.prefix(2), radix: 16) ?? 0
        let dark = colorScheme == .dark
        return Color(hue: Double(byte) / 255, saturation: dark ? 0.45 : 0.75, brightness: dark ? 0.95 : 0.62)
    }

    private func copy() {
        let spaced = OMEMOFingerprint.spaced(fingerprint).lowercased()
        guard !spaced.isEmpty else { return }
        UIPasteboard.general.string = spaced
        router.showStatusToast(.normal(
            iconName: "document.on.document",
            title: String(localized: "Omemo.fingerprint.copied", defaultValue: "Fingerprint copied")
        ))
    }
}

extension OMEMOTrustTone {
    var color: Color {
        switch self {
        case .good: return SharedStyle.Colors.Status.green
        case .plain: return SharedStyle.Colors.Text.sub
        case .pending: return SharedStyle.Colors.Status.orange
        case .bad: return SharedStyle.Colors.Status.red
        }
    }
}

// MARK: - One key

/// One key of the OMEMO keys window (trust-list.ts `#row`): its shield; its
/// name, #id and the versions it speaks, when it was last seen, and the key
/// in colour, one under the other; its trust at the end, a menu of Verified,
/// Accepted and Not trusted where it can be set. A key that changed says so
/// and shows the one it claims now, with Accept new key behind a confirm.
struct SharedOMEMOKeyRow: View {
    let device: OMEMODevice
    let onPick: (OMEMOTrustLevel) -> Void
    let onAccept: (String) -> Void
    @State private var confirmsAccept = false

    var body: some View {
        HStack(alignment: .top, spacing: SharedStyle.Space.x12) {
            Image(systemName: device.shieldSymbol)
                .font(SharedStyle.Fonts.glyph)
                .foregroundStyle(device.tone.color)
                .frame(width: 24)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                HStack(alignment: .firstTextBaseline, spacing: SharedStyle.Space.x8) {
                    nameLine
                    Spacer(minLength: SharedStyle.Space.x4)
                    trust
                }
                Text(device.seenText())
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                if device.hasKey {
                    SharedOMEMOKeyGroups(fingerprint: device.fingerprint)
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
        .padding(.vertical, SharedStyle.Space.x8)
        .accessibilityElement(children: .contain)
    }

    private var nameLine: some View {
        (Text(device.displayName)
            .font(SharedStyle.Fonts.callout.weight(.semibold))
            .foregroundStyle(device.name.isEmpty ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Text.main)
            + Text(verbatim: "  #\(device.id)")
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            + Text(verbatim: device.modeWord.map { " · \($0)" } ?? "")
            .font(SharedStyle.Fonts.caption)
            .foregroundStyle(SharedStyle.Colors.Text.sub))
            .lineLimit(2)
    }

    /// The word and its shield: a menu on a key that can be set, else plain.
    @ViewBuilder private var trust: some View {
        let label = HStack(spacing: SharedStyle.Space.x4) {
            Text(device.trustWord)
            Image(systemName: device.shieldSymbol)
        }
        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
        .foregroundStyle(device.tone.color)
        .lineLimit(1)
        .fixedSize()
        if device.hasTrustMenu {
            Menu {
                SharedOMEMOTrustMenu(current: device.level, onPick: onPick)
            } label: {
                label
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Omemo.trust.for", defaultValue: "Trust for device \(device.id): \(device.trustWord)"))
        } else {
            label
        }
    }

    private func newKey(_ claimed: String) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            Text(String(localized: "Omemo.devices.newKeyNote", defaultValue: "This device now uses a new key. Check it with the contact before you accept it"))
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(SharedStyle.Colors.Status.red)
            SharedOMEMOKeyGroups(fingerprint: claimed)
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) {
                confirmsAccept = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .alert(String(localized: "Omemo.devices.acceptKey.title", defaultValue: "Accept the new key?"), isPresented: $confirmsAccept) {
            Button(.globalCancel, role: .cancel) {}
            Button(String(localized: "Omemo.devices.acceptKey", defaultValue: "Accept new key")) { onAccept(claimed) }
        } message: {
            Text(String(localized: "Omemo.devices.acceptKey.message", defaultValue: "Accept only after checking the fingerprint with the contact"))
        }
    }
}

/// The trust menu's three entries, the current one ticked.
struct SharedOMEMOTrustMenu: View {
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

// MARK: - A set of keys

/// Someone's keys as one list (trust-list.ts `aim-trust-list`): the active
/// ones, the note while none was seen, the inactive ones under a fold
/// closed each time, and at the foot "Remove unused keys…" and "Set all
/// keys…" (from two keys), each asked first. Rows for a `Section`.
struct SharedOMEMOTrustList: View {
    @ObservedObject var model: OMEMODevicesModel
    let onError: (String) -> Void
    @State private var showsInactive = false
    @State private var confirmsClear = false
    @State private var setAll: OMEMOSetAllPlan?

    var body: some View {
        let active = model.devices.filter(\.active)
        let inactive = model.devices.filter { !$0.active }
        ForEach(active) { device in
            row(device)
        }
        if model.devices.isEmpty {
            Text(String(localized: "Omemo.devices.peerEmpty", defaultValue: "No keys seen for this contact yet"))
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        if !inactive.isEmpty {
            DisclosureGroup(isExpanded: $showsInactive) {
                ForEach(inactive) { device in
                    row(device)
                }
            } label: {
                Text(String(localized: "Omemo.devices.inactiveKeys", defaultValue: "Inactive keys"))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        if model.devices.filter(\.hasTrustMenu).count >= 2 || !inactive.isEmpty {
            foot(inactive: inactive.count)
        }
    }

    private func row(_ device: OMEMODevice) -> some View {
        SharedOMEMOKeyRow(
            device: device,
            onPick: { level in told { await model.setLevel(device, level) } },
            onAccept: { claimed in
                Task {
                    do {
                        try await model.acceptKey(device.id, fingerprint: claimed)
                    } catch {
                        onError(TackyAPI.isAnotherKey(error)
                            ? OMEMOChatWords.keyChanged
                            : String(localized: "Omemo.devices.acceptKey.failed", defaultValue: "The new key could not be accepted"))
                    }
                }
            }
        )
    }

    /// a trust given, and said when the key changed under it
    private func told(_ trust: @escaping () async -> Bool) {
        Task {
            if await !trust() { onError(OMEMOChatWords.keyChanged) }
        }
    }

    private func foot(inactive: Int) -> some View {
        HStack {
            if inactive > 0 {
                Button(String(localized: "Omemo.devices.clearInactive", defaultValue: "Remove unused keys…")) {
                    confirmsClear = true
                }
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            Spacer(minLength: 0)
            if model.devices.filter(\.hasTrustMenu).count >= 2 {
                Menu(String(localized: "Omemo.devices.setAllKeys", defaultValue: "Set all keys…")) {
                    SharedOMEMOTrustMenu(current: model.commonLevel) { setAll = model.setAllPlan($0) }
                }
                .fixedSize()
            }
        }
        .buttonStyle(.borderless)
        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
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
                defaultValue: "The keys of \(inactive) devices no device list names any more are deleted. Those in use add themselves back."
            ))
        }
        .confirmationDialog(setAllTitle, isPresented: setAllShown, titleVisibility: .visible, presenting: setAll) { plan in
            setAllButtons(plan)
        } message: { plan in
            if plan.level == .verified {
                Text(String(localized: "Omemo.devices.setAll.verifiedNote", defaultValue: "Verified means you compared each key with the person"))
            }
        }
    }

    /// Set, and where some keys were refused, Set with those too (trust-list.ts `#setAll`), on the keys the question
    /// named
    @ViewBuilder private func setAllButtons(_ plan: OMEMOSetAllPlan) -> some View {
        if !plan.plain.isEmpty {
            Button(String(localized: "Omemo.devices.setAll.set", defaultValue: "Set")) {
                told { await model.setAllLevel(plan, withRefused: false) }
            }
        }
        if !plan.refused.isEmpty {
            let refused = plan.refused.count
            Button(String(localized: "Omemo.devices.setAll.withRefused", defaultValue: "Set, also the \(refused) not trusted")) {
                told { await model.setAllLevel(plan, withRefused: true) }
            }
        }
        Button(.globalCancel, role: .cancel) {}
    }

    private var setAllTitle: String {
        let word = setAll?.level.title ?? ""
        return String(localized: "Omemo.devices.setAll.title", defaultValue: "Set all keys to “\(word)”?")
    }

    private var setAllShown: Binding<Bool> {
        Binding(get: { setAll != nil }, set: { if !$0 { setAll = nil } })
    }
}
