import SwiftUI

/// what a secret chat's buttons ask of libtacky
enum SecretChatAct {
    case accept, decline, cancel, restart, end, delete
}

/// in the composer's place while a secret chat takes no words: their request with its answers, our wait with Cancel,
/// or how it ended with one large Start again
struct SecretChatGate: View {
    @ObservedObject var secret: SecretSession
    let name: String
    /// it was ended by our going away
    var left = false
    let act: (SecretChatAct) -> Void

    var body: some View {
        VStack(spacing: SharedStyle.Space.x8) {
            HStack(spacing: SharedStyle.Space.x8) {
                if secret.phase == .awaiting { ProgressView() }
                Text(SecretWords.gate(secret.phase, failure: secret.failure, name: name, left: left))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            switch secret.phase {
            case .requested:
                HStack(spacing: SharedStyle.Space.x8) {
                    Button(SecretWords.decline) { act(.decline) }
                        .buttonStyle(.kitSecondary)
                        .accessibilityIdentifier("chat.secret.decline")
                    Button(SecretWords.accept) { act(.accept) }
                        .buttonStyle(.kitPrimary)
                        .accessibilityIdentifier("chat.secret.accept")
                }

            case .awaiting:
                Button(String(localized: .globalCancel)) { act(.cancel) }
                    .buttonStyle(.kitSecondary)
                    .accessibilityIdentifier("chat.secret.cancel")

            case .plaintext, .finished:
                Button(SecretWords.restart) { act(.restart) }
                    .buttonStyle(.kitPrimary)
                    .accessibilityIdentifier("chat.secret.restart")

            case .keyChanged, .encrypted:
                EmptyView()
            }
        }
        .padding(.horizontal, SharedStyle.Space.x8)
        .padding(.vertical, SharedStyle.Space.x4)
        .animation(SharedStyle.Motion.fade, value: secret.phase)
    }
}

/// a secret chat with no message yet
struct SecretChatEmpty: View {
    let name: String

    var body: some View {
        KitEmptyState(title: SecretWords.with(name), systemImage: "lock.fill", message: SecretWords.lasts)
            .allowsHitTesting(false)
    }
}
