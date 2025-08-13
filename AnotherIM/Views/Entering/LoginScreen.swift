import Combine
import SwiftUI

struct LoginScreen: View {
    @Environment(\.router) var router

    enum Field {
        case userJid
        case password
    }

    @FocusState private var focus: Field?

    @State private var jidStr: String = ""
    @State private var pass: String = ""

    @State private var loginStep = AccountsState.AddStep.done

    var body: some View {
        ZStack {
            // background
            Color.Material.Background.light
                .ignoresSafeArea()

            // content
            VStack(spacing: 32) {
                // icon
                Image.logo
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 120, height: 120)

                // texts
                VStack(spacing: 10) {
                    Text(L10n.Login.title)
                        .font(.head1l)
                        .foregroundColor(.Material.Text.main)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(L10n.Login.subtitle)
                        .font(.body2)
                        .foregroundColor(.Material.Text.sub)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }

                VStack(spacing: 16) {
                    UniversalInputCollection.TextField(
                        prompt: L10n.Login.Hint.jid,
                        text: $jidStr,
                        focus: $focus,
                        fieldType: .userJid,
                        contentType: .emailAddress,
                        keyboardType: .emailAddress,
                        submitLabel: .next,
                        action: {
                            focus = .password
                        }
                    )
                    UniversalInputCollection.SecureField(
                        prompt: L10n.Login.Hint.password,
                        text: $pass,
                        focus: $focus,
                        fieldType: .password,
                        submitLabel: .go,
                        action: {
                            focus = nil
                        }
                    )

                    Button {
                        focus = nil
                        Task.detached {
                            await appStore.send(.accounts(.addAction(.addWithLogin(jid: jidStr, pass: pass))))
                        }
                    } label: {
                        Text(L10n.Login.btn)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!loginInputValid)

                    Button {
                        router.dismissScreen()
                    } label: {
                        Text("\(Image(systemName: "chevron.left")) \(L10n.Global.back)")
                            .foregroundColor(.Material.Elements.active)
                            .font(.body2)
                    }
                }
                .skeleton { loginStep == .inProgress }
            }
            .padding(.horizontal, 32)
            .skeleton { loginStep == .inProgress }
        }
        .onChange(of: loginStep) { _, newStep in
            if newStep == .failure {
                router.showAlert(
                    .alert,
                    title: L10n.Global.Error.title,
                    subtitle: L10n.Login.error
                ) {
                    Button(L10n.Global.ok, role: .cancel) {
                        Task {
                            await appStore.send(.accounts(.addAction(.resetStep)))
                        }
                    }
                }
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                loginStep = state.accounts.addAccountStep
            }
        }
    }

    private var loginInputValid: Bool {
        !jidStr.isEmpty && !pass.isEmpty && UniversalInputCollection.Validators.isEmail(jidStr)
    }
}
