import SwiftUI

/// what a secret chat's buttons ask of libtacky
enum SecretChatAct {
    case accept, decline, cancel, restart, end, delete, verify
}

/// in the composer's place while a secret chat takes no words: their request with its answers, our wait with Cancel,
/// how it ended with one large Start again, or that their device is offline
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

            case .keyChanged:
                Button(String(localized: "SecretChat.reviewKey", defaultValue: "Review key…")) { act(.verify) }
                    .buttonStyle(.kitPrimary)
                    .accessibilityIdentifier("chat.secret.review")

            case .encrypted:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity)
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

/// under the header, one line at a time: that they ended it or went offline; while encrypted, a verification going on,
/// what went wrong, else that nobody has verified yet; none once verified. a changed key has the whole gate
struct SecretChatStrip: View {
    @ObservedObject var secret: SecretSession
    let name: String
    let act: (SecretChatAct) -> Void

    static func isShown(_ secret: SecretSession) -> Bool {
        secret.phase == .finished(byPeer: true)
            || secret.takesWords && (secret.isAway || secret.check != .none || secret.failure != nil || secret.phase == .encrypted(.untrusted))
    }

    var body: some View {
        if Self.isShown(secret) {
            KitStrip {
                switch secret.check {
                case _ where !secret.takesWords: words(SecretWords.endedBy(name))

                case _ where secret.isAway: words(SecretWords.away(name))

                case .asked(let question): line(SecretWords.asks(question, name: name), button: SecretWords.answer) { act(.verify) }

                case .running:
                    ProgressView()
                    words(String(localized: "SecretChat.strip.running", defaultValue: "Verifying…"))

                case .succeeded: line(SecretWords.verified(name), close: secret.closeCheck)

                case .failed:
                    line(SecretWords.mismatch, button: SecretWords.tryAgain) {
                        secret.closeCheck()
                        act(.verify)
                    }

                case .aborted: line(SecretWords.cancelled, close: secret.closeCheck)

                case .none:
                    if secret.failure == .peer {
                        // their device lost the keys: what is written here is lost too
                        line(SecretWords.words(.peer, name: name), button: SecretWords.restart) { act(.restart) }
                    } else if let failure = secret.failure {
                        line(SecretWords.words(failure, name: name), close: secret.closeFailure)
                    } else {
                        line(SecretWords.whoIsThere(name), button: SecretWords.verify) { act(.verify) }
                    }
                }
            }
        }
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .lineLimit(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func line(_ text: String, button: String, _ action: @escaping () -> Void) -> some View {
        words(text)
        Button(button, action: action)
            .buttonStyle(.kitChip)
            .fixedSize()
            .accessibilityIdentifier("chat.secret.strip")
    }

    @ViewBuilder
    private func line(_ text: String, close: @escaping () -> Void) -> some View {
        words(text)
        KitCloseButton(action: close)
    }
}
