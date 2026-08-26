import SwiftUI

struct SharedOMEMODeviceView: View {
    let group: OMEMODeviceGroup
    let isWorking: Bool
    let onTrustChange: (OMEMOTrust, [OMEMOIdentitySnapshot]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.medium) {
            HStack {
                Text(L10n.Omemo.Security.Identities.device)
                    .font(.body3)
                Spacer()
                Text("\(group.deviceID)")
                    .font(.body3)

                if group.currentDevice {
                    Text("(\(L10n.Security.Devices.current))")
                        .font(.body4)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }
            ForEach(presentedIdentities) { identity in
                VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
                    HStack(spacing: UIConstants.Spacing.small) {
                        Text(L10n.Omemo.Security.Status.protocol)
                            .font(.body3)
                        Spacer()
                        Text(identity.title)
                            .font(.body3)
                    }

                    HStack(spacing: UIConstants.Spacing.small) {
                        Text(L10n.Omemo.Security.Status.section)
                            .font(.body3)
                        Spacer()
                        Menu {
                            Button(OMEMOTrust.trusted.title) {
                                trustBinding(identity).wrappedValue = .trusted
                            }

                            Button(OMEMOTrust.distrusted.title) {
                                trustBinding(identity).wrappedValue = .distrusted
                            }
                        } label: {
                            Group {
                                HStack(spacing: UIConstants.Spacing.small) {
                                    Text(identity.trust.title)
                                    Image(systemName: "chevron.down")
                                }
                            }
                            .font(.body2)
                            .foregroundStyle(Color.Sunsetberry.steelblue)
                        }
                        .disabled(group.currentDevice || isWorking)
                        .foregroundStyle(
                            identity.trust.isUserSettable
                                ? Color.Material.Elements.active
                                : Color.Material.Text.sub
                        )
                    }

                    SharedOMEMOFingerprintView(fingerprint: identity.primary.fingerprint)
                        .padding(.top, UIConstants.Padding.small)
                }
            }
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.small)
    }

    private var presentedIdentities: [PresentedIdentity] {
        Dictionary(grouping: group.identities) { identity in
            identity.fingerprint.lowercased()
        }
        .map { fingerprint, identities in
            PresentedIdentity(
                fingerprint: fingerprint,
                identities: identities.sorted {
                    $0.protocol.sortOrder > $1.protocol.sortOrder
                }
            )
        }
        .sorted { lhs, rhs in
            if lhs.primary.protocol.sortOrder != rhs.primary.protocol.sortOrder {
                return lhs.primary.protocol.sortOrder > rhs.primary.protocol.sortOrder
            }
            return lhs.fingerprint < rhs.fingerprint
        }
    }

    private func trustBinding(_ identity: PresentedIdentity) -> Binding<OMEMOTrust> {
        Binding(
            get: { identity.trust },
            set: { trust in
                guard trust.isUserSettable else { return }
                onTrustChange(trust, identity.identities)
            }
        )
    }
}

private struct PresentedIdentity: Identifiable {
    let fingerprint: String
    let identities: [OMEMOIdentitySnapshot]

    var id: String {
        fingerprint
    }

    var primary: OMEMOIdentitySnapshot {
        identities[0]
    }

    var trust: OMEMOTrust {
        let values = Set(identities.map(\.trust))
        return values.count == 1 ? primary.trust : .unknown
    }

    var title: String {
        let protocols = Set(identities.map(\.protocol))
        if protocols.contains(.omemo2), protocols.contains(.omemo1) {
            return L10n.Omemo.Security.Proto.omemo21
        }
        return primary.protocol.title
    }
}

// MARK: - preview Sandbox
// private struct OMEMODevicePreviewSandbox: View {
//     @State private var trust: OMEMOTrust = .trusted
//
//     // swiftlint:disable:next force_try
//     private let jid = try! BareJID("test@another.im")
//
//     var body: some View {
//         SharedOMEMODeviceView(
//             group: group,
//             isWorking: false,
//             onTrustChange: { trust, _ in
//                 self.trust = trust
//             }
//         )
//         .background(Color.Material.Background.dark)
//         .padding()
//     }
//
//     private var group: OMEMODeviceGroup {
//         OMEMODeviceGroup(
//             jid: jid,
//             deviceID: 358_033_794,
//             identities: [
//                 identity(protocol: .omemo2),
//                 identity(protocol: .omemo1)
//             ]
//         )
//     }
//
//     private func identity(protocol: OMEMOProtocol) -> OMEMOIdentitySnapshot {
//         OMEMOIdentitySnapshot(
//             jid: jid,
//             protocol: `protocol`,
//             deviceID: 358_033_794,
//             trust: trust,
//             currentDevice: true,
//             fingerprint: "0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF0123456789ABCDEF"
//         )
//     }
// }
//
// #Preview {
//     OMEMODevicePreviewSandbox()
//     Text("ME")
// }
