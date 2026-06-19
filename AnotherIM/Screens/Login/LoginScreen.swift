import SwiftfulRouting
import SwiftUI

struct LoginScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: LoginViewModel

    enum Field: Hashable {
        case userJid
        case password
    }

    @FocusState private var focus: Field?

    init(viewModel: LoginViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        // content
        VStack(alignment: .center, spacing: 32) {
            // icon
            Image.logo
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 120, height: 120)

            // texts
            VStack(spacing: UIConstants.Spacing.default) {
                Text(L10n.Login.title)
                    .font(.head1semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .fixedSize(horizontal: true, vertical: false)
                Text(L10n.Login.subtitle)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: UIConstants.Spacing.medium) {
                    Text(L10n.Login.noAccount)
                        .font(.body2)
                        .foregroundStyle(Color.Material.Text.main)

                    Button {
                        router.showScreen(.push) { _ in
                            Text("WAIT ME")
                            // RegistrationScreen(
                            //     viewModel: RegistrationViewModel(appEnv: env)
                            // )
                        }
                    } label: {
                        Text(L10n.Login.createNew)
                            .font(.body2)
                            .underline()
                            .foregroundStyle(Color.Material.Text.sub)
                            .contentShape(Rectangle())
                    }
                }
            }

            VStack(spacing: UIConstants.Input.externalPadding) {
                // login
                SharedInputView(header: L10n.Login.Label.jid) {
                    UniversalInputCollection.TextField(
                        prompt: L10n.Login.Hint.jid,
                        text: $viewModel.jidText,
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
                        text: $viewModel.password,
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
                    Task {
                        await viewModel.tryLogin()
                    }
                } label: {
                    Text(L10n.Login.btn)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!viewModel.isInputValid || viewModel.isLoading)
            }

            Spacer()
        }
        .padding(.horizontal, UIConstants.Padding.default)
        .skeleton { viewModel.isLoading }
        .navigationBarBackButtonHidden()
        // .navigationBarTitleDisplayMode(.inline)
        // .toolbar {
        //     SharedNavBarButton(
        //         placement: .navigation,
        //         image: Image(systemName: "chevron.left")
        //     ) {
        //         router.dismissScreen()
        //     }
        // }
        // .toolbarBackground(.hidden, for: .navigationBar)
        .sharedTopBar(
            title: nil,
            subtitle: nil,
            background: .clear,
            showsSeparator: false,
            search: nil,
            searchPresented: .constant(false),
            actionsPresented: .constant(false),
            pullTarget: .none,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            },
            trailing: {},
            actions: {}
        )
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .contentShape(Rectangle())
        .onTapGesture {
            focus = nil
        }
        .onChange(of: viewModel.loginPhase) { _, newPhase in
            switch newPhase {
            case .error(let err):
                router.showAlert(
                    .alert,
                    title: L10n.Global.error,
                    subtitle: err
                ) {
                    Button(L10n.Global.ok, role: .cancel) {
                        Task {
                            await viewModel.reset()
                        }
                    }
                }

            case .certApprovalRequested(let challenge):
                router.showScreen(.sheet) { _ in
                    CertificateApprovalSheet(
                        challenge: challenge,
                        approve: {
                            Task {
                                await viewModel.approveCert()
                            }
                        },
                        reject: {
                            Task {
                                await viewModel.rejectCert()
                            }
                        }
                    )
                }

            default:
                break
            }
        }
        .onAppear {
            focus = .userJid
        }
    }
}
