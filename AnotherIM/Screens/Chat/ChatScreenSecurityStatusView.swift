import SwiftUI

struct ChatScreenSecurityStatusView: View {
    let snapshot: OMEMODialogSnapshot?
    let action: () -> Void

    var body: some View {
        HStack(spacing: UIConstants.Spacing.medium) {
            Spacer()
            if showsProgress {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: iconName)
                    .font(.body3)
            }

            Text(text)
                .font(.body3)

            Image(systemName: "chevron.down")
                .font(.sub1)
            Spacer()
        }
        .foregroundStyle(Color.Material.Shape.black)
        .padding(.horizontal, UIConstants.Padding.default)
        .padding(.vertical, UIConstants.Padding.medium)
        .background(color.opacity(0.3))
        .onTapGesture {
            action()
        }
    }

    private var showsProgress: Bool {
        guard let snapshot else { return true }
        return snapshot.status == .discoveringDevices
            || (snapshot.status == .fetchingBundles && snapshot.readinessActive)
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

        case .failed, .noDevices:
            return "lock.slash"

        case .blocked:
            return "lock.trianglebadge.exclamationmark"

        case .discoveringDevices, .fetchingBundles:
            return "arrow.circlepath"
        }
    }

    private var text: String {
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

        case .blocked:
            return L10n.Omemo.Sync.plaintextRequested

        case .failed:
            return L10n.Omemo.Sync.setupFailed
        }
    }

    private var color: Color {
        guard let snapshot else { return Color.Rainbow.yellowDark500 }
        switch snapshot.status {
        case .readyOMEMO1, .readyOMEMO2:
            return Color.Rainbow.greenDark500

        case .discoveringDevices, .fetchingBundles:
            return Color.Rainbow.yellowDark500

        case .untrustedIdentity, .blocked:
            return Color.Rainbow.orangeDark800

        case .disabled, .noDevices, .failed:
            return Color.Rainbow.red800
        }
    }
}
