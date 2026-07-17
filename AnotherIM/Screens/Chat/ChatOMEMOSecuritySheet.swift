import SwiftfulRouting
import SwiftUI

private typealias Strings = L10n.Omemo.Security

struct ChatOMEMOSecuritySheet: View {
    @Environment(\.router) private var router
    @ObservedObject var viewModel: ChatViewModel

    var body: some View {
        List {
            statusSection
            policySection
            identitiesSection
            actionsSection
        }
        .sharedTopBar(
            title: Strings.title,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
    }

    private var statusSection: some View {
        Section(Strings.Status.section) {
            LabeledContent(
                Strings.Status.peer,
                value: viewModel.chat.peerJID.rawValue
            )
            LabeledContent(
                Strings.Status.state,
                value: viewModel.omemoDialog?.status.title ?? Strings.Status.loading
            )

            if let snapshot = viewModel.omemoDialog {
                LabeledContent(
                    Strings.Status.protocol,
                    value: snapshot.effectiveProtocol.title
                )
                LabeledContent(
                    Strings.Status.trustedDevices,
                    value: String(snapshot.trustedCount)
                )
                LabeledContent(
                    Strings.Status.unknownDevices,
                    value: String(snapshot.unknownCount)
                )
                LabeledContent(
                    Strings.Status.distrustedDevices,
                    value: String(snapshot.distrustedCount)
                )
                LabeledContent(
                    Strings.Status.missingBundles,
                    value: String(snapshot.missingBundleCount)
                )

                if let lastError = snapshot.lastError, !lastError.isEmpty {
                    Text(lastError)
                        .foregroundStyle(Color.Rainbow.red800)
                }
            }
        }
    }

    private var policySection: some View {
        Section {
            Picker(Strings.Policy.title, selection: policyBinding) {
                Text(Strings.Policy.accountDefault)
                    .tag(OMEMOPolicy?.none)

                ForEach(OMEMOPolicy.allCases) { policy in
                    Text(policy.title)
                        .tag(Optional(policy))
                }
            }
            .disabled(viewModel.isOMEMOWorking)
        } header: {
            Text(Strings.Policy.section)
        } footer: {
            Text(Strings.Policy.footer)
        }
    }

    private var identitiesSection: some View {
        Section(Strings.Identities.section) {
            if viewModel.omemoIdentities.isEmpty {
                Text(Strings.Identities.empty)
                    .foregroundStyle(Color.Material.Text.sub)
            } else {
                ForEach(viewModel.omemoIdentities) { identity in
                    identityRow(identity)
                }
            }
        }
    }

    private func identityRow(_ identity: OMEMOIdentitySnapshot) -> some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Strings.Identities.device(Int(identity.deviceID)))
                        .font(.body2)
                    Text(identity.protocol.title)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }

                Spacer()

                Picker(
                    Strings.Identities.trust,
                    selection: trustBinding(identity)
                ) {
                    if identity.trust == .unknown {
                        Text(OMEMOTrust.unknown.title)
                            .tag(OMEMOTrust.unknown)
                            .disabled(true)
                    }
                    Text(OMEMOTrust.trusted.title)
                        .tag(OMEMOTrust.trusted)
                    Text(OMEMOTrust.distrusted.title)
                        .tag(OMEMOTrust.distrusted)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .disabled(viewModel.isOMEMOWorking)
            }

            Text(groupedFingerprint(identity.fingerprint))
                .font(.system(.caption, design: .monospaced))
                .textSelection(.enabled)
        }
        .padding(.vertical, UIConstants.Padding.small)
    }

    private var actionsSection: some View {
        Section {
            Button(Strings.Actions.synchronize) {
                viewModel.synchronizeOMEMO()
            }
            .disabled(viewModel.isOMEMOSynchronizing || viewModel.isOMEMOWorking)

            Button(Strings.Actions.reset, role: .destructive) {
                viewModel.resetOMEMOSessions()
            }
            .disabled(viewModel.isOMEMOWorking)
        }
    }

    private var policyBinding: Binding<OMEMOPolicy?> {
        Binding(
            get: {
                guard viewModel.dialogPolicyOverride?.hasOverride == true else {
                    return nil
                }
                return viewModel.dialogPolicyOverride?.policy
            },
            set: { policy in
                viewModel.setDialogPolicy(policy)
            }
        )
    }

    private func trustBinding(_ identity: OMEMOIdentitySnapshot) -> Binding<OMEMOTrust> {
        Binding(
            get: {
                viewModel.omemoIdentities.first(where: { $0.id == identity.id })?.trust
                    ?? identity.trust
            },
            set: { trust in
                guard trust != .unknown else { return }
                viewModel.setTrust(trust, for: identity)
            }
        )
    }

    private func groupedFingerprint(_ value: String) -> String {
        stride(from: 0, to: value.count, by: 8).map { offset in
            let start = value.index(value.startIndex, offsetBy: offset)
            let end = value.index(
                start,
                offsetBy: min(8, value.distance(from: start, to: value.endIndex))
            )
            return String(value[start ..< end])
        }.joined(separator: " ")
    }
}
