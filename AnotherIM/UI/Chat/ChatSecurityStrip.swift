import SwiftUI

/// The strip under the bar while the chat is not plainly encrypted: off, no device to encrypt to, keys to review,
/// or still loading. The padlock is the switch; this says why, tinted by how much it matters, and opens the keys.
struct ChatScreenSecurityStatusView: View {
    let state: ChatSecurityState
    let action: () -> Void

    var body: some View {
        KitStrip(action: action) {
            if state == .loading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: iconName)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
            }
            Text(text)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(SharedStyle.Fonts.footnote.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .accessibilityHidden(true)
        }
        .accessibilityHint(String(localized: .omemoSecurityTitle))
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
