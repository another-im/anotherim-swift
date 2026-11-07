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
        case websocketURL
    }

    @FocusState private var focus: Field?

    init(viewModel: LoginViewModel, onCompleted: ((BareJID) -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onCompleted = onCompleted
    }

    var body: some View {
        ScrollView {
            // content
            VStack(alignment: .center, spacing: 32) {
                // icon
                Image(.logo)
                    .resizable()
                    .scaledToFit()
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
                                if viewModel.isInputValid {
                                    viewModel.startLogin()
                                }
                            }
                        )
                    }

                    advancedBlock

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
            // The top bar is a safe-area inset already: the scroll view
            // starts under it.
            .padding(.top, SharedStyle.Spacing.halfBig)
        }
        .scrollDismissesKeyboard(.interactively)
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
                        viewModel.reset()
                    }
                }

            case .completed(let bareJID):
                onCompleted?(bareJID)

            case .idle, .inProgress:
                break
            }
        }
        .onDisappear {
            viewModel.reset()
        }
        .onAppear {
            focus = .userJid
        }
    }
}

private extension LoginScreen {
    /// The WebSocket endpoint, folded away: most servers are found by their
    /// domain (the backend resolves SRV and XEP-0156); one behind a proxy
    /// with nothing published can be named here.
    @ViewBuilder
    var advancedBlock: some View {
        VStack(spacing: SharedStyle.Input.externalPadding) {
            Button {
                withAnimation {
                    viewModel.showsAdvanced.toggle()
                }
            } label: {
                HStack(spacing: SharedStyle.Spacing.small) {
                    Text(String(localized: "Login.advanced", defaultValue: "Advanced"))
                        .font(SharedStyle.Fonts.body2)
                    Image(systemName: viewModel.showsAdvanced ? "chevron.up" : "chevron.down")
                        .font(SharedStyle.Fonts.body3)
                }
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if viewModel.showsAdvanced {
                SharedInputView(
                    header: String(localized: "Login.label.websocketUrl", defaultValue: "WebSocket URL"),
                    info: String(
                        localized: "Login.websocketUrl.info",
                        defaultValue: "Optional. Only when the server publishes no endpoint: wss://example.com/xmpp-websocket"
                    )
                ) {
                    UniversalInputCollection.TextField(
                        prompt: String(localized: "Login.Hint.websocketUrl", defaultValue: "wss://example.com/xmpp-websocket"),
                        text: $viewModel.websocketURL,
                        focus: $focus,
                        fieldType: .websocketURL,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .done,
                        error: websocketErrorBinding,
                        action: {
                            focus = nil
                        }
                    )
                }
            }
        }
    }

    var websocketErrorBinding: Binding<String?> {
        Binding(
            get: { viewModel.websocketURLError },
            set: { _ in }
        )
    }
}
