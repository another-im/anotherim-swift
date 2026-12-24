import SwiftUI

struct SecretDevices: Identifiable {
    let id = UUID()
    let list: [ContactDevice]
}

/// which of the contact's devices a secret chat is with
struct SecretDeviceSheet: View {
    @Environment(\.dismiss) private var dismiss

    let name: String
    let devices: [ContactDevice]
    let onPick: (ContactDevice) -> Void

    var body: some View {
        NavigationStack {
            KitForm {
                KitSection(title: String(localized: "SecretChat.device.which", defaultValue: "With which of \(name)’s devices?")) {
                    ForEach(devices) { device in
                        Button {
                            dismiss()
                            onPick(device)
                        } label: {
                            KitRow(
                                title: device.name.isEmpty ? String(localized: "Omemo.devices.unnamed", defaultValue: "Unnamed device") : device.name,
                                subtitle: device.tag,
                                value: device.seenText(),
                                leading: { KitIconTile(systemImage: device.systemImage, tint: Color(.systemBlue)) },
                                trailing: { EmptyView() }
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .kitSheetFormBar(SecretWords.start, cancelTitle: String(localized: .globalCancel)) { dismiss() }
        }
        .presentationDetents([.medium, .large])
    }
}
