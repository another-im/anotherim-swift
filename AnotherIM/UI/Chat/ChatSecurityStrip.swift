import SwiftUI

/// The narrow strip right under the bar while the chat is not plainly encrypted: off, no device to encrypt to, keys
/// to review, or still loading. The padlock is the switch; this says why, tinted by how much it matters, and opens
/// the keys. Thinner than a finger, so its touch runs on below it.
struct ChatScreenSecurityStatusView: View {
    let state: ChatSecurityState
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(SharedStyle.Fonts.caption.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.vertical, SharedStyle.Space.x4)
                .frame(maxWidth: .infinity)
                .background(color.opacity(0.18))
                .contentShape(Rectangle())
                .overlay(alignment: .top) {
                    Color.clear
                        .frame(height: SharedStyle.Size.hitTarget)
                        .contentShape(Rectangle())
                }
        }
        .buttonStyle(KitRowButtonStyle())
        .accessibilityHint(String(localized: .omemoSecurityTitle))
        .accessibilityIdentifier("chat.securityStrip")
        .transition(.move(edge: .top).combined(with: .opacity))
        // over the pins, which are drawn after it
        .zIndex(1)
    }

    var text: String {
        switch state {
        case .loading: String(localized: .omemoSyncStateLoading)
        case .disabled: String(localized: .omemoPolicyDisabledThis)
        case .bridged: OMEMOChatWords.bridged
        case .noDevices: String(localized: .omemoSyncNoDevices)
        case .review: String(localized: .omemoSyncKeysReview)
        case .encrypted: String(localized: .omemoPolicyEncrypted)
        }
    }

    var color: Color {
        switch state {
        case .loading: SharedStyle.Colors.Status.yellow
        case .review: SharedStyle.Colors.Status.orange
        case .disabled, .bridged: SharedStyle.Colors.Status.notEncrypted
        case .noDevices: SharedStyle.Colors.Status.red
        case .encrypted: SharedStyle.Colors.Status.green
        }
    }
}
