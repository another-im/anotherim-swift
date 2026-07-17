import SwiftUI

struct ChatScreenSecurityStatusView: View {
    let snapshot: OMEMODialogSnapshot?
    let isSynchronizing: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: UIConstants.Spacing.small) {
                if isSynchronizing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: iconName)
                        .font(.body3)
                }

                Text(text)
                    .font(.body3)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "chevron.right")
                    .font(.sub1)
            }
            .foregroundStyle(Color.Material.Shape.black)
            .padding(.horizontal, UIConstants.Padding.default)
            .padding(.vertical, UIConstants.Padding.medium)
            .background(color.opacity(0.3))
        }
        .buttonStyle(.plain)
    }

    private var iconName: String {
        guard let snapshot else { return "arrow.circlepath" }
        switch snapshot.status {
        case .readyOMEMO1, .readyOMEMO2:
            return "lock.fill"

        case .disabled:
            return "lock.open"

        case .untrustedIdentity:
            return "lock.trianglebadge.exclamationmark"

        case .failed, .noDevices, .requiredUnavailable:
            return "lock.slash"

        case .discoveringDevices, .fetchingBundles:
            return "arrow.circlepath"
        }
    }

    private var text: String {
        if isSynchronizing {
            return L10n.Omemo.Sync.establishing
        }
        guard let snapshot else {
            return L10n.Omemo.Sync.stateLoading
        }

        switch snapshot.status {
        case .readyOMEMO1:
            return L10n.Omemo.Ready.omemo1

        case .readyOMEMO2:
            return L10n.Omemo.Ready.omemo2

        case .disabled:
            return snapshot.effectivePolicy == .plaintext
                ? L10n.Omemo.Policy.disabledThis
                : L10n.Omemo.Policy.disabled

        case .discoveringDevices:
            return L10n.Omemo.Sync.discovering

        case .fetchingBundles:
            return L10n.Omemo.Sync.Keys.fetching

        case .noDevices:
            return L10n.Omemo.Sync.noDevices

        case .untrustedIdentity:
            return L10n.Omemo.Sync.Keys.review

        case .requiredUnavailable:
            return L10n.Omemo.Sync.unavailable

        case .failed:
            return snapshot.lastError ?? L10n.Omemo.Sync.setupFailed
        }
    }

    private var color: Color {
        guard let snapshot else { return Color.Rainbow.yellowDark500 }
        switch snapshot.status {
        case .readyOMEMO1, .readyOMEMO2:
            return Color.Rainbow.greenDark500

        case .discoveringDevices, .fetchingBundles:
            return Color.Rainbow.yellowDark500

        case .untrustedIdentity:
            return Color.Rainbow.orangeDark800

        case .disabled, .noDevices, .requiredUnavailable, .failed:
            return Color.Rainbow.red800
        }
    }
}
