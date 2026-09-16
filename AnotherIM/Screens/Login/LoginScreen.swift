import SwiftfulRouting
import SwiftUI

struct LoginScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: LoginViewModel
    private let onCompleted: ((BareJID) -> Void)?

    enum Field: Hashable {
        case userJid
        case password
    }

    @FocusState private var focus: Field?

    init(viewModel: LoginViewModel, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onCompleted = onCompleted
    }

    var body: some View {
        // content
        VStack(alignment: .center, spacing: 32) {
            // icon
            Image(.logo)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 120, height: 120)

            // texts
            VStack(spacing: SharedStyle.Spacing.default) {
                Text(.loginTitle)
                    .font(SharedStyle.Fonts.head1semibold)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .fixedSize(horizontal: true, vertical: false)
                Text(.loginSubtitle)
                    .font(SharedStyle.Fonts.body2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: SharedStyle.Spacing.medium) {
                    Text(.loginNoAccount)
                        .font(SharedStyle.Fonts.body2)
                        .foregroundStyle(SharedStyle.Colors.Text.main)

                    Button {
                        router.showScreen(.push) { _ in
                            RegistrationScreen(
                                viewModel: RegistrationViewModel(appEnv: env),
                                onCompleted: onCompleted
                            )
                        }
                    } label: {
                        Text(.loginCreateNew)
                            .font(SharedStyle.Fonts.body2)
                            .underline()
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .contentShape(Rectangle())
                    }
                }
            }

            VStack(spacing: SharedStyle.Input.externalPadding) {
                // login
                SharedInputView(header: String(localized: .loginLabelJid)) {
                    UniversalInputCollection.TextField(
                        prompt: String(localized: .loginHintJid),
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
                SharedInputView(header: String(localized: .loginLabelPassword)) {
                    UniversalInputCollection.SecureField(
                        prompt: String(localized: .loginHintPassword),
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
                    viewModel.startLogin()
                } label: {
                    Text(.loginBtn)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!viewModel.isInputValid || viewModel.isLoading)
            }

            Spacer()
        }
        .padding(.horizontal, SharedStyle.Padding.default)
        .skeleton { viewModel.isLoading }
        .navigationBarBackButtonHidden()
        .sharedTopBar(
            title: nil,
            subtitle: nil,
            background: .clear,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .background(
            SharedStyle.Colors.Background.light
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
                    title: String(localized: .globalError),
                    subtitle: err
                ) {
                    Button(.globalOk, role: .cancel) {
                        Task {
                            await viewModel.reset()
                        }
                    }
                }

            case .certApprovalRequested(let challenge):
                router.showScreen(.sheet) { sheetRouter in
                    CertificateApprovalSheet(
                        challenge: challenge,
                        approve: {
                            sheetRouter.dismissScreen()
                            Task {
                                await viewModel.approveCert()
                            }
                        },
                        reject: {
                            sheetRouter.dismissScreen()
                            Task {
                                await viewModel.rejectCert()
                            }
                        }
                    )
                }

            case .completed(let bareJID):
                onCompleted?(bareJID)

            default:
                break
            }
        }
        .onDisappear {
            Task {
                await viewModel.reset()
            }
        }
        .onAppear {
            focus = .userJid
        }
    }
}
