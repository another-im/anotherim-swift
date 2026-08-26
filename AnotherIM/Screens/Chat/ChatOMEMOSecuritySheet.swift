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
            if !viewModel.omemoOwnIdentityBlockers.isEmpty {
                ownIdentitiesSection
            }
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
            }
        }
    }

    private var policySection: some View {
        Section {
            if let policy = viewModel.omemoDialog?.effectivePolicy {
                LabeledContent(Strings.Policy.title, value: policy.title)

                if let reason = viewModel.omemoDialog?.policyReason, !reason.isEmpty {
                    LabeledContent(Strings.Policy.reason, value: reason)
                }

                if policy == .blocked {
                    Button(Strings.Policy.confirmPlaintext) {
                        viewModel.confirmOMEMOPlaintext()
                    }
                    .disabled(viewModel.isOMEMOWorking)
                } else if policy == .plaintext {
                    Button(Strings.Policy.resumeEncrypted) {
                        viewModel.resumeOMEMOEncrypted()
                    }
                    .disabled(viewModel.isOMEMOWorking)
                }
            } else {
                LabeledContent(Strings.Policy.title, value: Strings.Status.loading)
            }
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
                ForEach(viewModel.omemoIdentities.groupedByDevice()) { group in
                    deviceGroupRow(group)
                }
            }
        }
    }

    private func deviceGroupRow(_ group: OMEMODeviceGroup) -> some View {
        SharedOMEMODeviceView(
            group: group,
            isWorking: viewModel.isOMEMOWorking,
            onTrustChange: { trust, identities in
                viewModel.setTrust(trust, for: identities)
            }
        )
    }

    private var ownIdentitiesSection: some View {
        Section {
            ForEach(viewModel.omemoOwnIdentityBlockers.groupedByDevice()) { group in
                deviceGroupRow(group)
            }
        } header: {
            Text(Strings.Identities.ownSection)
        } footer: {
            Text(Strings.Identities.ownFooter)
        }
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
}
