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
        VStack(alignment: .leading) {
            // navigation
            if focus == nil {
                SharedNavBarButton(
                    image: Image(systemName: "chevron.left")
                ) {
                    router.dismissScreen()
                }
                .padding(.leading, UIConstants.defaultPadding)
                .zIndex(1)
                .skeleton { loginStep == .inProgress }
            }

            Spacer()

            // content
            VStack(alignment: .center, spacing: 32) {
                // icon
                Image.logo
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 120, height: 120)

                // texts
                VStack(spacing: UIConstants.defaultSpacing) {
                    Text(L10n.Login.title)
                        .font(.head1semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .fixedSize(horizontal: true, vertical: false)
                    Text(L10n.Login.subtitle)
                        .font(.body2)
                        .foregroundStyle(Color.Material.Text.sub)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Text(L10n.Login.noAccount)
                            .font(.body2)
                            .foregroundColor(.Material.Text.main)

                        Button {
                            router.showScreen(.push) { _ in
                                RegistrationScreen()
                            }
                        } label: {
                            Text(L10n.Login.createNew)
                                .font(.body2)
                                .underline()
                                .foregroundColor(.Material.Text.sub)
                                .contentShape(Rectangle())
                        }
                    }
                }

                VStack(spacing: UIConstants.inputExternalPadding) {
                    // login
                    SharedInputView(header: L10n.Login.Label.jid) {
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
                    }

                    // password
                    SharedInputView(header: L10n.Login.Label.password) {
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
                    }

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
                }
                .skeleton { loginStep == .inProgress }

                Spacer()
            }
            .padding(.horizontal, UIConstants.defaultPadding)
            .skeleton { loginStep == .inProgress }
        }
        .navigationBarBackButtonHidden()
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .overlay {
            Color.clear
                .contentShape(Rectangle())
                .allowsHitTesting(focus != nil)
                .onTapGesture {
                    focus = nil
                }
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
        .onAppear {
            focus = .userJid
        }
    }

    private var loginInputValid: Bool {
        !jidStr.isEmpty && !pass.isEmpty && UniversalInputCollection.Validators.isEmail(jidStr)
    }
}
