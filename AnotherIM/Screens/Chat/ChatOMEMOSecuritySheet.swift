// import SwiftUI
//
// struct ChatOMEMOSecuritySheet: View {
//     @Environment(\.dismiss) private var dismiss
//     @ObservedObject var viewModel: ChatViewModel
//
//     var body: some View {
//         Text("TEST ME")
//     }
//
//     // var body: some View {
//     //     NavigationStack {
//     //         List {
//     //             statusSection
//     //             policySection
//     //             identitiesSection
//     //             actionsSection
//     //         }
//     //         .navigationTitle("Encryption")
//     //         .toolbar {
//     //             ToolbarItem(placement: .confirmationAction) {
//     //                 Button(L10n.Global.ok) {
//     //                     dismiss()
//     //                 }
//     //             }
//     //         }
//     //     }
//     // }
//     //
//     // private var statusSection: some View {
//     //     Section("Status") {
//     //         LabeledContent("Peer", value: viewModel.chat.peerJID.rawValue)
//     //         LabeledContent("State", value: statusText)
//     //         if let snapshot = viewModel.omemoDialog {
//     //             LabeledContent("Protocol", value: protocolText(snapshot.effectiveProtocol))
//     //             LabeledContent("Trusted devices", value: String(snapshot.trustedCount))
//     //             LabeledContent("Unknown devices", value: String(snapshot.unknownCount))
//     //             LabeledContent("Distrusted devices", value: String(snapshot.distrustedCount))
//     //             LabeledContent("Missing bundles", value: String(snapshot.missingBundleCount))
//     //             if let lastError = snapshot.lastError, !lastError.isEmpty {
//     //                 Text(lastError)
//     //                     .foregroundStyle(Color.Rainbow.red800)
//     //             }
//     //         }
//     //     }
//     // }
//     //
//     // private var policySection: some View {
//     //     VStack {
//     //         Text("Chat policy")
//     //         Section {
//     //             Picker("Policy", selection: policyBinding) {
//     //                 Text("Use account default").tag(OMEMOPolicy?.none)
//     //                 ForEach(OMEMOPolicy.allCases) { policy in
//     //                     Text(policy.title).tag(Optional(policy))
//     //                 }
//     //             }
//     //             .disabled(viewModel.isOMEMOWorking)
//     //         } footer: {
//     //             Text("Plaintext is sent only after an explicit policy change or explicit fallback action.")
//     //         }
//     //     }
//     // }
//     //
//     // private var identitiesSection: some View {
//     //     Section("Encryption keys") {
//     //         if viewModel.omemoIdentities.isEmpty {
//     //             Text("No identities observed")
//     //                 .foregroundStyle(Color.Material.Text.sub)
//     //         } else {
//     //             ForEach(viewModel.omemoIdentities) { identity in
//     //                 VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
//     //                     HStack {
//     //                         VStack(alignment: .leading, spacing: 2) {
//     //                             Text("Device \(identity.deviceID)")
//     //                                 .font(.body2)
//     //                             Text(protocolText(identity.protocol))
//     //                                 .font(.body3)
//     //                                 .foregroundStyle(Color.Material.Text.sub)
//     //                         }
//     //                         Spacer()
//     //                         Picker("Trust", selection: trustBinding(identity)) {
//     //                             if identity.trust == .unknown {
//     //                                 Text("Unknown").tag(OMEMOTrust.unknown)
//     //                                     .disabled(true)
//     //                             }
//     //                             Text("Trusted").tag(OMEMOTrust.trusted)
//     //                             Text("Distrusted").tag(OMEMOTrust.distrusted)
//     //                         }
//     //                         .labelsHidden()
//     //                         .pickerStyle(.menu)
//     //                         .disabled(viewModel.isOMEMOWorking)
//     //                     }
//     //
//     //                     Text(groupedFingerprint(identity.fingerprint))
//     //                         .font(.system(.caption, design: .monospaced))
//     //                         .textSelection(.enabled)
//     //                 }
//     //                 .padding(.vertical, UIConstants.Padding.small)
//     //             }
//     //         }
//     //     }
//     // }
//     //
//     // private var actionsSection: some View {
//     //     Section {
//     //         Button("Synchronize keys") {
//     //             viewModel.synchronizeOMEMO()
//     //         }
//     //         .disabled(viewModel.isOMEMOSynchronizing || viewModel.isOMEMOWorking)
//     //
//     //         Button("Reset sessions", role: .destructive) {
//     //             viewModel.resetOMEMOSessions()
//     //         }
//     //         .disabled(viewModel.isOMEMOWorking)
//     //     }
//     // }
//     //
//     // private var policyBinding: Binding<OMEMOPolicy?> {
//     //     Binding(
//     //         get: {
//     //             guard viewModel.dialogPolicyOverride?.hasOverride == true else { return nil }
//     //             return viewModel.dialogPolicyOverride?.policy
//     //         },
//     //         set: viewModel.setDialogPolicy
//     //     )
//     // }
//     //
//     // private func trustBinding(_ identity: OMEMOIdentitySnapshot) -> Binding<OMEMOTrust> {
//     //     Binding(
//     //         get: {
//     //             viewModel.omemoIdentities.first(where: { $0.id == identity.id })?.trust ?? identity.trust
//     //         },
//     //         set: { trust in
//     //             guard trust != .unknown else { return }
//     //             viewModel.setTrust(trust, for: identity)
//     //         }
//     //     )
//     // }
//     //
//     // private var statusText: String {
//     //     guard let status = viewModel.omemoDialog?.status else { return "Loading" }
//     //     switch status {
//     //     case .disabled:
//     //         return "Disabled"
//     //     case .discoveringDevices:
//     //         return "Discovering devices"
//     //     case .fetchingBundles:
//     //         return "Fetching bundles"
//     //     case .readyOMEMO1, .readyOMEMO2:
//     //         return "Ready"
//     //     case .noDevices:
//     //         return "No devices"
//     //     case .untrustedIdentity:
//     //         return "Trust required"
//     //     case .requiredUnavailable:
//     //         return "Required but unavailable"
//     //     case .failed:
//     //         return "Failed"
//     //     }
//     // }
//     //
//     // private func protocolText(_ value: OMEMOProtocol) -> String {
//     //     switch value {
//     //     case .none:
//     //         return "None"
//     //     case .omemo1:
//     //         return "OMEMO 1"
//     //     case .omemo2:
//     //         return "OMEMO 2"
//     //     }
//     // }
//     //
//     // private func groupedFingerprint(_ value: String) -> String {
//     //     stride(from: 0, to: value.count, by: 8).map { offset in
//     //         let start = value.index(value.startIndex, offsetBy: offset)
//     //         let end = value.index(start, offsetBy: min(8, value.distance(from: start, to: value.endIndex)))
//     //         return String(value[start ..< end])
//     //     }.joined(separator: " ")
//     // }
// }
