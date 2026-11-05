import AnotherComponents
import AnotherDesign
import AnotherFormat
import AnotherModels
import AnotherModelsFixtures
import SecurityCore
import SwiftUI

/// What can be done to a device, from its row and its page; each takes the
/// device as the model has it now.
struct DeviceActions {
    /// The device by id as the model has it now (its page follows the
    /// trust that comes back); nil once it is gone.
    let latest: @MainActor (String) -> KeyDevice?
    let pick: (KeyDevice, TrustChoice) -> Void
    var accept: ((KeyDevice) -> Void)?
    var remove: ((KeyDevice) -> Void)?
    /// A contact's chat: its page offers Compare Keys.
    var compare: ChatSecurityModel?
}

/// "Set all" in a section's header, a menu of the three choices; the one
/// every device shares is checked.
struct DevicesHeader: View {
    let title: Text
    let devices: [KeyDevice]
    let onPick: (TrustChoice) -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            title
            Spacer(minLength: Space.small)
            if devices.canSetAll {
                Menu {
                    Picker(selection: Binding(get: { devices.commonTrust }, set: { if let choice = $0 { onPick(choice) } })) {
                        ForEach(TrustChoice.allCases, id: \.self) { choice in
                            choiceText(choice).tag(Optional(choice))
                        }
                    } label: {
                        Text("Set all", bundle: .module)
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text("Set all", bundle: .module)
                }
                .menuStyle(.button)
                .buttonStyle(.borderless)
                .fixedSize()
                .textCase(nil)
                .accessibilityIdentifier("security.setAll")
            }
        }
    }
}

func choiceText(_ choice: TrustChoice) -> Text {
    switch choice {
    case .trusted: Text("Trust", bundle: .module)
    case .undecided: Text("Undecided", bundle: .module)
    case .untrusted: Text("Don't trust", bundle: .module)
    }
}

/// One device in a list: a shield in the colour of its trust, its name and
/// id, the trust in words and the start of its key, opening its page. A
/// device whose key changed has a second row with the one way out.
struct DeviceRow: View {
    let device: KeyDevice
    let actions: DeviceActions
    @State private var accepting = false
    @State private var removing = false

    var body: some View {
        NavigationLink {
            DevicePage(initial: device, actions: actions)
        } label: {
            HStack(spacing: Space.medium) {
                Image(systemName: device.shield).font(.title2).foregroundStyle(device.tone).frame(minWidth: 28).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    deviceName(device).font(.listTitle).foregroundStyle(device.label.isEmpty ? .secondary : .primary).lineLimit(1)
                    (Text(verbatim: "#\(device.device) · ") + device.trustWord + device.versionWord)
                        .font(.footnote).foregroundStyle(device.trust == .compromised ? Color.negative : .secondary)
                    if device.hasKey {
                        Text(verbatim: device.shortFingerprint).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .accessibilityIdentifier("security.device.\(device.device)")
        .modifier(RemoveActions(onRemove: actions.remove.map { _ in { removing = true } }))
        .confirmationDialog(Text("Remove this device?", bundle: .module), isPresented: $removing, titleVisibility: .visible) {
            Button(role: .destructive) { actions.remove?(device) } label: { Text("Remove device", bundle: .module) }
        } message: {
            removeMessage
        }
        if !device.newFingerprint.isEmpty, let accept = actions.accept {
            VStack(alignment: .leading, spacing: Space.small) {
                newKeyWarning
                Button { accepting = true } label: { Text("Accept new key", bundle: .module) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("security.accept.\(device.device)")
            }
            .acceptAlert(isPresented: $accepting, fingerprint: device.newFingerprint) { accept(device) }
        }
    }
}

/// One device's page: its key in full, the new one when it changed, the
/// trust as a choice of three, Compare Keys in a contact's chat, Remove
/// for one's own.
struct DevicePage: View {
    let initial: KeyDevice
    let actions: DeviceActions
    @State private var accepting = false
    @State private var removing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let device = actions.latest(initial.id) ?? initial
        Form {
            Section {
                VStack(spacing: Space.small) {
                    Image(systemName: device.shield).font(.largeTitle).foregroundStyle(device.tone).accessibilityHidden(true)
                    deviceName(device).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                    (Text(verbatim: "#\(device.device) · ") + device.trustWord + device.versionWord)
                        .font(.subheadline).foregroundStyle(device.trust == .compromised ? Color.negative : .secondary)
                    if let last = device.lastActive {
                        Text("Last message \(TimeText().lastSeen(last))", bundle: .module).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                .listRowBackground(Color.clear)
            }
            if !device.newFingerprint.isEmpty {
                Section {
                    newKeyWarning
                    FingerprintView(device.newFingerprint)
                    if actions.accept != nil {
                        Button { accepting = true } label: { Text("Accept new key", bundle: .module) }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("security.accept.\(device.device)")
                            .acceptAlert(isPresented: $accepting, fingerprint: device.newFingerprint) { actions.accept?(device) }
                    }
                } header: {
                    Text("New key", bundle: .module)
                }
            }
            Section {
                if device.hasKey {
                    FingerprintView(device.fingerprint)
                } else {
                    Text("Its key has not arrived yet, so it cannot be trusted.", bundle: .module).foregroundStyle(.secondary)
                }
            } header: {
                Text("Fingerprint", bundle: .module)
            } footer: {
                Text("Compare a fingerprint with the one their device shows before you trust it.", bundle: .module)
            }
            if device.isSettable {
                Section {
                    // It does not move by itself: the trust that comes back says where it is.
                    Picker(selection: Binding(get: { device.trust.choice }, set: { if let choice = $0 { actions.pick(device, choice) } })) {
                        ForEach(device.choices, id: \.self) { choice in
                            choiceText(choice).tag(Optional(choice))
                        }
                    } label: {
                        Text("Trust", bundle: .module)
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .accessibilityIdentifier("security.trust.\(device.device)")
                } header: {
                    Text("Trust", bundle: .module)
                }
            }
            if let compare = actions.compare, compare.ownCode != nil {
                Section {
                    NavigationLink {
                        KeyCompareView(model: compare)
                    } label: {
                        Label { Text("Compare Keys", bundle: .module) } icon: { Image(systemName: "qrcode") }
                    }
                    .accessibilityIdentifier("security.device.compare")
                }
            }
            if actions.remove != nil {
                Section {
                    Button(role: .destructive) { removing = true } label: { Text("Remove device", bundle: .module) }
                        .accessibilityIdentifier("security.device.remove")
                        .confirmationDialog(Text("Remove this device?", bundle: .module), isPresented: $removing, titleVisibility: .visible) {
                            Button(role: .destructive) {
                                actions.remove?(device)
                                dismiss()
                            } label: {
                                Text("Remove device", bundle: .module)
                            }
                        } message: {
                            removeMessage
                        }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(deviceName(device))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

@MainActor private var newKeyWarning: some View {
    Label {
        Text("This device now uses a new key. Check it with its owner before you accept it.", bundle: .module)
    } icon: {
        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warning)
    }
    .font(.footnote)
}

private var removeMessage: Text {
    Text("It is taken off your device lists and its keys are deleted: it can no longer read new encrypted messages. If it is still in use, it adds itself back the next time it connects.", bundle: .module)
}

private extension View {
    /// Accepting a changed key asks first, the new key in the question.
    func acceptAlert(isPresented: Binding<Bool>, fingerprint: String, accept: @escaping () -> Void) -> some View {
        alert(Text("Accept the new key?", bundle: .module), isPresented: isPresented) {
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button(action: accept) { Text("Accept new key", bundle: .module) }
        } message: {
            Text("Accept it only if you checked this fingerprint with its owner. Messages are then encrypted to the new key.", bundle: .module)
                + Text(verbatim: "\n\n" + fingerprintGroups(fingerprint).joined(separator: " "))
        }
    }
}

private extension KeyDevice {
    var shield: String {
        switch trust {
        case .trusted: verified ? "checkmark.shield.fill" : "checkmark.shield"
        case .undecided: "questionmark.circle"
        case .untrusted: "xmark.shield"
        case .compromised: "exclamationmark.shield.fill"
        }
    }

    var tone: Color {
        switch trust {
        case .trusted: .positive
        case .undecided: .warning
        case .untrusted, .compromised: .negative
        }
    }

    /// A trusted key the user did not check themselves says so.
    var trustWord: Text {
        let word = switch trust {
        case .trusted where verified: Text("Verified", bundle: .module)
        case .trusted: Text("Trusted, not verified", bundle: .module)
        case .undecided: Text("Undecided", bundle: .module)
        case .untrusted: Text("Not trusted", bundle: .module)
        case .compromised: Text("Key changed", bundle: .module)
        }
        return active ? word : word + Text(verbatim: " · ") + Text("inactive", bundle: .module)
    }

    /// The key's first two groups, enough to tell devices apart in a list.
    var shortFingerprint: String {
        fingerprintGroups(fingerprint).prefix(2).joined(separator: " ") + " …"
    }
}

/// A row's Remove, as a swipe on a phone and a context menu everywhere.
/// The swipe only asks (a destructive role would take the row away before
/// the answer), so it is red by tint and never a full swipe.
private struct RemoveActions: ViewModifier {
    let onRemove: (() -> Void)?

    func body(content: Content) -> some View {
        if let onRemove {
            content
                .swipeActions(allowsFullSwipe: false) { Button(action: onRemove) { Text("Remove", bundle: .module) }.tint(.red) }
                .contextMenu { Button(role: .destructive, action: onRemove) { Label { Text("Remove device", bundle: .module) } icon: { Image(systemName: "trash") } } }
        } else {
            content
        }
    }
}

func deviceName(_ device: KeyDevice) -> Text {
    device.label.isEmpty ? Text("Unnamed device", bundle: .module) : Text(verbatim: device.label)
}

/// This device: its name and id, and its key once it has one.
struct OwnDeviceRow<Trailing: View>: View {
    let own: OwnDevice
    @ViewBuilder var trailing: Trailing

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                (own.label.isEmpty ? Text("This device", bundle: .module) : Text(verbatim: own.label)).font(.listTitle).lineLimit(1)
                if own.device != 0 {
                    Text(verbatim: "#\(own.device)").font(.footnote).foregroundStyle(.secondary).fixedSize()
                }
                Spacer(minLength: 0)
                trailing
            }
            if own.fingerprint.isEmpty {
                Text("This device gets its key once the account has connected.", bundle: .module).font(.footnote).foregroundStyle(.secondary)
            } else {
                FingerprintView(own.fingerprint)
            }
        }
        .padding(.vertical, Space.tight)
        // A container: on a bare stack the id would be every child's, its buttons' too.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("security.ownDevice")
    }
}

#Preview("Device, key changed") {
    NavigationStack {
        DevicePage(
            initial: KeyDevice(owner: "alice.smith@example.org", device: 301, label: "Phone", fingerprint: Fixtures.fingerprint(3), trust: .compromised, newFingerprint: Fixtures.fingerprint(4)),
            actions: DeviceActions(latest: { _ in nil }, pick: { _, _ in }, accept: { _ in })
        )
    }
}

#Preview("Device, own account, large type") {
    NavigationStack {
        DevicePage(
            initial: KeyDevice(owner: Fixtures.account, device: 12, label: "Laptop", fingerprint: Fixtures.fingerprint(5), trust: .trusted),
            actions: DeviceActions(latest: { _ in nil }, pick: { _, _ in }, remove: { _ in })
        )
    }
    .dynamicTypeSize(.accessibility2)
}

extension KeyDevice {
    /// " · OMEMO 2", " · OMEMO 0.3", " · OMEMO 2 and 0.3"; empty while not known.
    var versionWord: Text {
        switch (versions.contains("v2"), versions.contains("legacy")) {
        case (true, true): Text(verbatim: " · ") + Text("OMEMO 2 and 0.3", bundle: .module)
        case (true, false): Text(verbatim: " · OMEMO 2")
        case (false, true): Text(verbatim: " · OMEMO 0.3")
        case (false, false): Text(verbatim: "")
        }
    }
}
