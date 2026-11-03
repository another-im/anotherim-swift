import AnotherComponents
import AnotherModels
import AnotherModelsFixtures
import SecurityCore
import SwiftUI

/// An account's security, from its settings page: this device's name, id
/// and key; the account's other devices with their trust, blind trust, and
/// the ways to clear old ones out; the server certificates accepted for it.
public struct AccountSecurityView: View {
    @State private var model: AccountKeysModel
    private let client: SecurityClient
    @State private var renaming = false
    @State private var label = ""
    @State private var clearing = false
    @State private var confirmsBlindTrust = false

    public init(account: String, client: SecurityClient) {
        _model = State(initialValue: AccountKeysModel(account: account, client: client))
        self.client = client
    }

    private var keys: AccountKeys { model.keys }

    public var body: some View {
        Form {
            Section {
                OwnDeviceRow(own: keys.own) {
                    Button {
                        label = keys.own.label
                        renaming = true
                    } label: {
                        Text("Rename", bundle: .module)
                    }
                    .buttonStyle(.borderless)
                    .disabled(keys.own.fingerprint.isEmpty)
                    .accessibilityIdentifier("security.rename")
                }
                if let code = model.ownCode {
                    DisclosureGroup {
                        QRCodeView(code).frame(maxWidth: 240).frame(maxWidth: .infinity)
                    } label: {
                        Label { Text("Code for your other devices", bundle: .module) } icon: { Image(systemName: "qrcode") }
                    }
                }
            } header: {
                Text("This device", bundle: .module)
            } footer: {
                Text("Your contacts see this fingerprint for this device.", bundle: .module)
            }
            Section {
                // On weakens what encryption promises, so it asks; off goes at once.
                Toggle(isOn: Binding(get: { keys.blindTrust }, set: { on in
                    if on { confirmsBlindTrust = true } else { Task { await model.setBlindTrust(false) } }
                })) {
                    Text("Trust new devices automatically", bundle: .module)
                }
                .accessibilityIdentifier("security.blindTrust")
                ForEach(model.devices) { device in
                    DeviceRow(device: device, actions: DeviceActions(
                        latest: { id in model.keys.devices.first { $0.id == id } },
                        pick: { device, choice in Task { await model.setTrust(device, choice) } },
                        remove: { device in Task { await model.remove(device) } }
                    ))
                }
                if model.devices.isEmpty {
                    Text(model.isLoaded ? "No other devices yet." : "Reading your devices…", bundle: .module).foregroundStyle(.secondary)
                }
            } header: {
                DevicesHeader(title: Text("Other devices", bundle: .module), devices: model.devices) { choice in Task { await model.setAll(choice) } }
            } footer: {
                Text("Blind trust applies to this account: new keys are trusted until you decide otherwise.", bundle: .module)
            }
            if model.inactiveCount > 0 {
                Section {
                    Button(role: .destructive) { clearing = true } label: {
                        Text("Clear \(model.inactiveCount) inactive devices", bundle: .module)
                    }
                    .accessibilityIdentifier("security.clearInactive")
                }
            }
            CertificatesSection(account: model.account, client: client)
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Security", bundle: .module))
        .disabled(model.isWorking)
        .task { await model.follow() }
        .alert(Text("Not done", bundle: .module), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(role: .cancel) {} label: { Text("OK", bundle: .module) }
        } message: {
            Text(verbatim: model.error ?? "")
        }
        .alert(Text("Device name", bundle: .module), isPresented: $renaming) {
            TextField(text: $label) { Text("Device name", bundle: .module) }
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button {
                let label = label
                Task { await model.rename(label) }
            } label: { Text("Save", bundle: .module) }
        }
        .alert(Text("Trust new devices automatically?", bundle: .module), isPresented: $confirmsBlindTrust) {
            Button(role: .cancel) {} label: { Text("Cancel", bundle: .module) }
            Button { Task { await model.setBlindTrust(true) } } label: { Text("Trust Automatically", bundle: .module) }
        } message: {
            Text("A device added to your account, or a key someone slipped in, is trusted without your check until you decide otherwise.", bundle: .module)
        }
        .confirmationDialog(Text("Clear inactive devices?", bundle: .module), isPresented: $clearing, titleVisibility: .visible) {
            Button(role: .destructive) { Task { await model.forgetInactive() } } label: { Text("Clear Inactive Devices", bundle: .module) }
        } message: {
            Text("The keys of the devices your account no longer lists are deleted from this device. A device still in use adds itself back the next time it connects.", bundle: .module)
        }
    }
}

#Preview {
    NavigationStack {
        AccountSecurityView(account: Fixtures.account, client: .fixture())
    }
}
