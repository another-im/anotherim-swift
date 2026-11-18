import SwiftUI

/// The line under the header while the chat is not plainly encrypted: off,
/// no device to encrypt to, or keys to review. The composer padlock is the
/// switch; this says why and opens the keys.
struct ChatScreenSecurityStatusView: View {
    let state: ChatSecurityState
    let action: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.medium) {
            Spacer()
            if state == .loading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: iconName)
                    .font(SharedStyle.Fonts.subheadline)
            }

            Text(text)
                .font(SharedStyle.Fonts.subheadline)

            Image(systemName: "chevron.down")
                .font(SharedStyle.Fonts.caption2)
            Spacer()
        }
        .foregroundStyle(SharedStyle.Colors.Shape.black)
        .padding(.horizontal, SharedStyle.Padding.default)
        .padding(.vertical, SharedStyle.Padding.medium)
        .background(color.opacity(0.3))
        .contentShape(Rectangle())
        .onTapGesture {
            action()
        }
    }

    private var iconName: String {
        switch state {
        case .loading: "arrow.circlepath"
        case .disabled: "lock.open"
        case .noDevices: "lock.slash"
        case .review: "lock.trianglebadge.exclamationmark"
        case .encrypted: "lock.fill"
        }
    }

    private var text: String {
        switch state {
        case .loading: String(localized: .omemoSyncStateLoading)
        case .disabled: String(localized: .omemoPolicyDisabledThis)
        case .noDevices: String(localized: .omemoSyncNoDevices)
        case .review: String(localized: .omemoSyncKeysReview)
        case .encrypted: String(localized: .omemoPolicyEncrypted)
        }
    }

    private var color: Color {
        switch state {
        case .loading: SharedStyle.Colors.Status.yellow
        case .review: SharedStyle.Colors.Status.orange
        case .disabled, .noDevices: SharedStyle.Colors.Status.red
        case .encrypted: SharedStyle.Colors.Status.green
        }
    }
}
