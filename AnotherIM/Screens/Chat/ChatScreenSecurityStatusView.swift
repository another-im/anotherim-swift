import SwiftUI

struct ChatScreenSecurityStatusView: View {
    let snapshot: OMEMODialogSnapshot?
    let action: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            Spacer()
            if showsProgress {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: iconName)
                    .font(SharedStyle.Fonts.body3)
            }

            Text(text)
                .font(SharedStyle.Fonts.body3)

            Image(systemName: "chevron.down")
                .font(SharedStyle.Fonts.sub1)
            Spacer()
        }
        .foregroundStyle(SharedStyle.Colors.Shape.black)
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.medium)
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
            return String(localized: .omemoSyncStateLoading)
        }

        switch snapshot.status {
        case .readyOMEMO1:
            return String(localized: .omemoReadyOmemo1)

        case .readyOMEMO2:
            return String(localized: .omemoReadyOmemo2)

        case .disabled:
            return snapshot.effectivePolicy == .plaintext
                ? String(localized: .omemoPolicyDisabledThis)
                : String(localized: .omemoPolicyDisabled)

        case .discoveringDevices:
            return String(localized: .omemoSyncDiscovering)

        case .fetchingBundles:
            return String(localized: .omemoSyncKeysFetching)

        case .noDevices:
            return String(localized: .omemoSyncNoDevices)

        case .untrustedIdentity:
            return String(localized: .omemoSyncKeysReview)

        case .blocked:
            return String(localized: .omemoSyncPlaintextRequested)

        case .failed:
            return String(localized: .omemoSyncSetupFailed)
        }
    }

    private var color: Color {
        guard let snapshot else { return SharedStyle.Colors.Status.yellow }
        switch snapshot.status {
        case .readyOMEMO1, .readyOMEMO2:
            return SharedStyle.Colors.Status.green

        case .discoveringDevices, .fetchingBundles:
            return SharedStyle.Colors.Status.yellow

        case .untrustedIdentity, .blocked:
            return SharedStyle.Colors.Status.orange

        case .disabled, .noDevices, .failed:
            return SharedStyle.Colors.Status.red
        }
    }
}
