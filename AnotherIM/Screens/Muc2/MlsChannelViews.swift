import SwiftUI

/// An MLS channel's composer slot (anotherim-js `views/mls-channel.ts`'s
/// composer gate): the composer itself while the channel is ready (or is
/// no MLS channel, or its status is not read yet), else one short line and
/// its way on -- Join again, Review the devices -- and the channel's sheet.
///
/// Written blind on 2026-11-23 (TACKY-MIGRATION.md §11): uncompiled.
struct MlsChannelComposerSlot<Composer: View>: View {
    @ObservedObject var store: MlsChannelStore
    let owner: BareJID
    let channel: String
    /// Only a group chat may be an MLS channel's.
    let enabled: Bool
    @ViewBuilder let composer: () -> Composer

    @State private var showsSheet = false
    @State private var busy = false

    private var gate: MlsChannelRules.Gate? {
        guard enabled, store.status(owner, channel) != nil else { return nil }
        return store.gate(owner, channel)
    }

    var body: some View {
        Group {
            switch gate {
            case .none, .plain?, .ready?:
                composer()
            case .waiting?:
                line(String(localized: "Mls.gate.waiting", defaultValue: "Setting up encryption…"), button: nil)
            case .compromised?:
                line(
                    String(localized: "Mls.gate.compromised", defaultValue: "Sending paused: an unverified device is here."),
                    button: (String(localized: "Mls.gate.review", defaultValue: "Review"), { showsSheet = true })
                )
            case .out(let reason)?:
                line(Self.outText(reason, error: store.status(owner, channel)?.error ?? ""), button: (
                    String(localized: "Mls.gate.join", defaultValue: "Join again"),
                    {
                        busy = true
                        Task {
                            await store.join(owner, channel: channel)
                            busy = false
                        }
                    }
                ))
            }
        }
        .sheet(isPresented: $showsSheet) {
            MlsChannelSheet(store: store, owner: owner, channel: channel)
        }
    }

    static func outText(_ reason: String, error: String) -> String {
        switch reason {
        case "removed": return String(localized: "Mls.gate.removed", defaultValue: "You were removed from this encrypted channel.")
        case "left": return String(localized: "Mls.gate.left", defaultValue: "You left this encrypted channel.")
        case "failed":
            return error.isEmpty
                ? String(localized: "Mls.gate.failed", defaultValue: "Could not join the encrypted channel.")
                : error
        default: return String(localized: "Mls.gate.none", defaultValue: "Join to read and write.")
        }
    }

    private func line(_ text: String, button: (String, () -> Void)?) -> some View {
        HStack(spacing: SharedStyle.Space.x12) {
            Image(systemName: "lock.shield")
                .foregroundStyle(SharedStyle.Colors.Text.sub)
            Text(text)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let button {
                Button(button.0, action: button.1)
                    .buttonStyle(.bordered)
                    .disabled(busy)
            }
        }
        .padding(SharedStyle.Space.x12)
        .materialBackground(cornerRadius: SharedStyle.CornerRadius.medium)
        .onTapGesture { showsSheet = true }
    }
}

/// An MLS channel's sheet: where it stands, history since joining, its
/// devices by person (ours first) with a "Not vouched" device's Remove, and
/// Join again or Leave. Conversations-like and short.
struct MlsChannelSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: MlsChannelStore
    let owner: BareJID
    let channel: String

    @State private var error: String?

    private var status: TackyTypes.MlsChannelStatus? { store.status(owner, channel) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(stateText, systemImage: stateIcon)
                    if let status, (status.devices ?? 0) > 0 {
                        Text(String(
                            localized: "Mls.sheet.counts",
                            defaultValue: "\(status.people ?? 0) people · \(status.devices ?? 0) devices"
                        ))
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    Text(String(localized: "Mls.sheet.history", defaultValue: "History starts when you join."))
                        .font(SharedStyle.Fonts.footnote)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                ForEach(MlsChannelRules.grouped(store.devices(owner, channel) ?? [], me: owner.rawValue), id: \.jid) { person in
                    Section(person.jid.isEmpty
                        ? String(localized: "Mls.sheet.unknown", defaultValue: "Unknown")
                        : person.jid
                    ) {
                        ForEach(person.devices, id: \.leaf) { device in
                            deviceRow(device)
                        }
                    }
                }
                Section {
                    switch MlsChannelRules.gate(status) {
                    case .out:
                        Button(String(localized: "Mls.gate.join", defaultValue: "Join again")) {
                            Task { error = await store.join(owner, channel: channel) }
                        }
                    case .ready, .compromised, .waiting:
                        Button(String(localized: "Mls.sheet.leave", defaultValue: "Leave encryption"), role: .destructive) {
                            Task { error = await store.leave(owner, channel: channel) }
                        }
                    case .plain:
                        EmptyView()
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle(String(localized: "Mls.sheet.title", defaultValue: "Encryption"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Mls.sheet.done", defaultValue: "Done")) { dismiss() }
                }
            }
        }
    }

    private var stateText: String {
        switch MlsChannelRules.gate(status) {
        case .ready: return String(localized: "Mls.state.ready", defaultValue: "End-to-end encrypted")
        case .waiting: return String(localized: "Mls.gate.waiting", defaultValue: "Setting up encryption…")
        case .compromised: return String(localized: "Mls.state.compromised", defaultValue: "An unverified device is here")
        case .out(let reason): return MlsChannelComposerSlot<EmptyView>.outText(reason, error: status?.error ?? "")
        case .plain: return String(localized: "Mls.state.off", defaultValue: "Not end-to-end encrypted")
        }
    }

    private var stateIcon: String {
        switch MlsChannelRules.gate(status) {
        case .ready: return "lock.fill"
        case .compromised: return "exclamationmark.shield"
        default: return "lock.open"
        }
    }

    private func deviceRow(_ device: TackyTypes.MlsChannelDevice) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                Text(device.trust == "own"
                    ? String(localized: "Mls.device.own", defaultValue: "This device")
                    : String(localized: "Mls.device.id", defaultValue: "Device \(device.device)")
                )
                Text(device.fingerprint.isEmpty ? "—" : String(device.fingerprint.prefix(24)))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            Spacer()
            if !device.vouched {
                Text(String(localized: "Mls.device.notVouched", defaultValue: "Not vouched"))
                    .foregroundStyle(.red)
                Button(String(localized: "Mls.device.remove", defaultValue: "Remove"), role: .destructive) {
                    Task { error = await store.remove(owner, channel: channel, device: device) }
                }
            } else if device.verified {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(.green)
            }
        }
    }
}
