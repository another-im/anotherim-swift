import SwiftUI

struct SharedOMEMODeviceView: View {
    let group: OMEMODeviceGroup
    let isWorking: Bool
    let onTrustChange: (OMEMOTrust, [OMEMOIdentitySnapshot]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: UIConstants.Spacing.default) {
            HStack(spacing: UIConstants.Spacing.small) {
                Text(L10n.Omemo.Security.Identities.device(Int(group.deviceID)))
                    .font(.body2)

                if group.currentDevice {
                    Text(L10n.Security.Devices.current)
                        .font(.body4)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }

            ForEach(presentedIdentities) { identity in
                VStack(alignment: .leading, spacing: UIConstants.Spacing.small) {
                    HStack(spacing: UIConstants.Spacing.small) {
                        Text(identity.title)
                            .font(.body3)
                            .foregroundStyle(Color.Material.Text.sub)

                        Spacer()

                        Picker(
                            L10n.Omemo.Security.Identities.trust,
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
                        .tint(Color.Material.Elements.active)
                        .disabled(group.currentDevice || isWorking)
                        .font(.body4)
                    }

                    SharedOMEMOFingerprintView(fingerprint: identity.primary.fingerprint)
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
