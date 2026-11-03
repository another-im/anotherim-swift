import AnotherComponents
import AnotherDesign
import AnotherModels
import AnotherModelsFixtures
import SecurityCore
import SwiftUI

/// Comparing keys with the peer: this device's code for them to scan (as
/// Conversations and Dino read it), the fingerprints to read out side by
/// side, and their code pasted in, which trusts the keys it names.
struct KeyCompareView: View {
    let model: ChatSecurityModel
    @State private var code = ""
    @State private var result: Verification?

    var body: some View {
        Form {
            if let own = model.ownCode {
                Section {
                    QRCodeView(own)
                        .frame(maxWidth: 240)
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel(Text("This device's code", bundle: .module))
                        .accessibilityIdentifier("security.ownCode")
                    FingerprintView(model.security.own.fingerprint)
                } header: {
                    Text("Show this to them", bundle: .module)
                } footer: {
                    Text("Scanning it on their device marks this device trusted there.", bundle: .module)
                }
            }
            Section {
                ForEach(model.devices.filter(\.hasKey)) { device in
                    VStack(alignment: .leading, spacing: Space.small) {
                        HStack(alignment: .firstTextBaseline) {
                            deviceName(device).font(.listTitle)
                            Text(verbatim: "#\(device.device)").font(.footnote).foregroundStyle(.secondary)
                        }
                        FingerprintView(device.fingerprint)
                    }
                }
            } header: {
                Text("Their keys", bundle: .module)
            } footer: {
                Text("Read them out together: each group should match what their device shows for this chat.", bundle: .module)
            }
            Section {
                TextField(text: $code, prompt: Text(verbatim: "xmpp:…?omemo-sid-…")) { Text("Their code as text", bundle: .module) }
                    .autocorrectionDisabled()
                    .onSubmit(verify)
                    .accessibilityIdentifier("security.code")
                    .labeled(Text("Code", bundle: .module))
                ScanCodeButton { scanned in
                    code = scanned
                    verify()
                }
                Button(action: verify) { Text("Verify", bundle: .module) }
                    .disabled(code.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("security.verify")
                if let result { resultText(result) }
            } header: {
                Text("Their code", bundle: .module)
            } footer: {
                Text("Paste the code their app shares. The keys it names are trusted; nothing else changes.", bundle: .module)
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Text("Compare Keys", bundle: .module))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func verify() {
        let code = code
        Task {
            let result = await model.verify(code: code)
            self.result = result
            AccessibilityNotification.Announcement(words(result)).post()
        }
    }

    @ViewBuilder private func resultText(_ result: Verification) -> some View {
        switch result {
        case .verified:
            Label { Text(verbatim: words(result)) } icon: { Image(systemName: "checkmark.seal.fill").foregroundStyle(.positive) }

        case .someoneElse, .noMatch:
            Text(verbatim: words(result)).foregroundStyle(.negative)
        }
    }

    /// Shown and announced.
    private func words(_ result: Verification) -> String {
        switch result {
        case .verified(let count): String(localized: "\(count) keys verified", bundle: .module)
        case .someoneElse: String(localized: "That code belongs to someone else.", bundle: .module)
        case .noMatch: String(localized: "No key of theirs matches that code.", bundle: .module)
        }
    }
}

#Preview {
    NavigationStack {
        KeyCompareView(model: {
            let model = ChatSecurityModel(chat: ChatID(account: Fixtures.account, jid: "alice.smith@example.org"), client: .fixture())
            Task { await model.reload() }
            return model
        }())
    }
}
