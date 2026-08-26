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
        VStack(alignment: .leading, spacing: UIConstants.Spacing.default) {
            HStack(spacing: UIConstants.Spacing.small) {
                Text(Strings.Identities.device(Int(group.deviceID)))
                    .font(.body2)
                if group.currentDevice {
                    Text(L10n.Security.Devices.current)
                        .font(.body4)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }

            ForEach(group.identities) { identity in
                identityProtocolRow(identity)
            }
        }
        .padding(.vertical, UIConstants.Padding.small)
    }

    private func identityProtocolRow(_ identity: OMEMOIdentitySnapshot) -> some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
            HStack {
                Text(identity.protocol.title)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)

                Spacer()

                Picker(
                    Strings.Identities.trust,
                    selection: trustBinding(identity)
                ) {
                    if !identity.trust.isUserSettable {
                        Text(identity.trust.title)
                            .tag(identity.trust)
                            .disabled(true)
                    }
                    Text(OMEMOTrust.trusted.title)
                        .tag(OMEMOTrust.trusted)
                    Text(OMEMOTrust.distrusted.title)
                        .tag(OMEMOTrust.distrusted)
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .disabled(identity.currentDevice || viewModel.isOMEMOWorking)
            }

            OMEMOFingerprintView(
                fingerprint: identity.fingerprint,
                type: identity.protocol
            )
        }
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

    private func trustBinding(_ identity: OMEMOIdentitySnapshot) -> Binding<OMEMOTrust> {
        Binding(
            get: {
                viewModel.omemoIdentities.first(where: { $0.id == identity.id })?.trust
                    ?? viewModel.omemoOwnIdentityBlockers.first(where: { $0.id == identity.id })?.trust
                    ?? identity.trust
            },
            set: { trust in
                guard trust.isUserSettable else { return }
                viewModel.setTrust(trust, for: identity)
            }
        )
    }
}

private struct OMEMOFingerprintView: View {
    let identityFingerprintStr: String
    let proto: OMEMOProtocol

    private let fingerprintGroups: [String]
    private let colors: [Color] = [
        .Rainbow.blueDark500,
        .Rainbow.yellowDark500,
        .Rainbow.blue500,
        .Rainbow.orangeDark500,
        .Rainbow.red500,
        .Rainbow.greenDark500,
        .Rainbow.magentaDark500,
        .Rainbow.tortoiseDark300
    ]

    init(fingerprint: String, type: OMEMOProtocol) {
        identityFingerprintStr = fingerprint
        proto = type
        fingerprintGroups = OMEMOFingerprintView.calcGroups(value: fingerprint, proto: type)
    }

    var body: some View {
        if fingerprintGroups.count != 8 {
            Text("Damaged fingerprint")
        } else {
            VStack(spacing: 8) {
                fingerprintRow(0 ..< 4)
                fingerprintRow(4 ..< 8)
            }
        }
    }

    private func fingerprintRow(_ range: Range<Int>) -> some View {
        HStack(spacing: 8) {
            ForEach(range, id: \.self) { index in
                Text(fingerprintGroups[index])
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(maxWidth: .infinity)
                    .font(.body3semibold)
                    .foregroundColor(colors[index])
            }
        }
    }

    private static func calcGroups(value: String, proto: OMEMOProtocol) -> [String] {
        let start = proto == .omemo1 ? 2 : 0
        return stride(from: start, to: value.count, by: 8)
            .map { offset in
                let start = value.index(value.startIndex, offsetBy: offset)
                let end = value.index(
                    start,
                    offsetBy: min(8, value.distance(from: start, to: value.endIndex))
                )
                return String(value[start ..< end])
            }
            .map { $0.uppercased() }
    }
}
