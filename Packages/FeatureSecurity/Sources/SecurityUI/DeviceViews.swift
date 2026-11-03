import AnotherComponents
import AnotherDesign
import AnotherModels
import SecurityCore
import SwiftUI

/// Trust as one segmented control (a menu at the accessibility sizes, where
/// the segments' words were cut): three-way, so a switch would lie about
/// "undecided"; nil picks no segment ("Set all" over devices that differ).
/// It does not move by itself: the trust that comes back says where it is.
struct TrustPicker: View {
    let selection: TrustChoice?
    var choices: [TrustChoice] = TrustChoice.allCases
    let onPick: (TrustChoice) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let picker = Picker(selection: Binding(get: { selection }, set: { if let choice = $0, choice != selection { onPick(choice) } })) {
            ForEach(choices, id: \.self) { choice in
                choiceText(choice).tag(Optional(choice))
            }
        } label: {
            Text("Trust", bundle: .module)
        }
        if typeSize.isAccessibilitySize {
            picker.pickerStyle(.menu)
        } else {
            picker.pickerStyle(.segmented).labelsHidden()
        }
    }

    private func choiceText(_ choice: TrustChoice) -> Text {
        switch choice {
        case .trusted: Text("Trust", bundle: .module)
        case .undecided: Text("Undecided", bundle: .module)
        case .untrusted: Text("Don't trust", bundle: .module)
        }
    }
}

/// "Set all" above the devices once two or more can be set.
struct SetAllRow: View {
    let devices: [KeyDevice]
    let onPick: (TrustChoice) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            Text("Set all", bundle: .module).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            TrustPicker(selection: devices.commonTrust, onPick: onPick)
        }
        .accessibilityIdentifier("security.setAll")
    }
}

/// One device: its name and id, what we make of it, its key, and the picker;
/// a device whose key changed shows the new key and the one way out.
struct DeviceRow: View {
    let device: KeyDevice
    let onPick: (TrustChoice) -> Void
    var onAccept: (() -> Void)?
    var onRemove: (() -> Void)?
    @State private var accepting = false
    @State private var removing = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.small) {
            // The id and the verdict under the name: beside it they wrapped and cut the name short.
            HStack(alignment: .firstTextBaseline, spacing: Space.small) {
                Image(systemName: shield).foregroundStyle(tone).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    deviceName(device).font(.listTitle).foregroundStyle(device.label.isEmpty ? .secondary : .primary).lineLimit(1)
                    (Text(verbatim: "#\(device.device) · ") + trustWord)
                        .font(.footnote).foregroundStyle(device.trust == .compromised ? Color.negative : .secondary)
                }
            }
            if device.hasKey {
                FingerprintView(device.fingerprint)
            } else {
                Text("Its key has not arrived yet, so it cannot be trusted.", bundle: .module).font(.footnote).foregroundStyle(.secondary)
            }
            if !device.newFingerprint.isEmpty {
                Label {
                    Text("This device now uses a new key. Check it with its owner before you accept it.", bundle: .module)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.warning)
                }
                .font(.footnote)
                FingerprintView(device.newFingerprint)
                if onAccept != nil {
                    Button { accepting = true } label: { Text("Accept new key", bundle: .module) }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("security.accept.\(device.device)")
                }
            }
            if device.isSettable {
                TrustPicker(selection: device.trust.choice, choices: device.choices, onPick: onPick)
                    .accessibilityIdentifier("security.trust.\(device.device)")
            }
        }
        .padding(.vertical, Space.tight)
        .accessibilityIdentifier("security.device.\(device.device)")
        .modifier(RemoveActions(onRemove: onRemove.map { _ in { removing = true } }))
        .alert(Text("Accept the new key?", bundle: .module), isPresented: $accepting) {
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button { onAccept?() } label: { Text("Accept new key", bundle: .module) }
        } message: {
            Text("Accept it only if you checked this fingerprint with its owner. Messages are then encrypted to the new key.", bundle: .module)
        }
        .confirmationDialog(Text("Remove this device?", bundle: .module), isPresented: $removing, titleVisibility: .visible) {
            Button(role: .destructive) { onRemove?() } label: { Text("Remove device", bundle: .module) }
        } message: {
            Text("It is taken off your device lists and its keys are deleted: it can no longer read new encrypted messages. If it is still in use, it adds itself back the next time it connects.", bundle: .module)
        }
    }

    private var shield: String {
        switch device.trust {
        case .trusted: device.verified ? "checkmark.shield.fill" : "checkmark.shield"
        case .undecided: "questionmark.circle"
        case .untrusted: "xmark.shield"
        case .compromised: "exclamationmark.shield.fill"
        }
    }

    private var tone: Color {
        switch device.trust {
        case .trusted: .positive
        case .undecided: .warning
        case .untrusted, .compromised: .negative
        }
    }

    /// A trusted key the user did not check themselves says so.
    private var trustWord: Text {
        let word = switch device.trust {
        case .trusted where device.verified: Text("Verified", bundle: .module)
        case .trusted: Text("Trusted, not verified", bundle: .module)
        case .undecided: Text("Undecided", bundle: .module)
        case .untrusted: Text("Not trusted", bundle: .module)
        case .compromised: Text("Key changed", bundle: .module)
        }
        return device.active ? word : word + Text(verbatim: " · ") + Text("inactive", bundle: .module)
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
        .accessibilityIdentifier("security.ownDevice")
    }
}
