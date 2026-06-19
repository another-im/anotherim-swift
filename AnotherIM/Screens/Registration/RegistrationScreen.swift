import SwiftfulRouting
import SwiftUI
import UIKit

struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: RegistrationViewModel

    enum Field: Hashable {
        case server
        case customServer
        case username
        case password
        case confirmPassword
        case captcha
    }

    @FocusState private var focus: Field?
    @State private var scrollTarget: Field?

    init(viewModel: RegistrationViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack {
            ScrollView {
                VStack(spacing: UIConstants.Padding.default) {
                    // content
                    VStack(alignment: .center, spacing: 32) {
                        // texts
                        VStack(spacing: UIConstants.Spacing.default) {
                            Text(L10n.Registration.title)
                                .font(.head1semibold)
                                .foregroundStyle(Color.Material.Text.main)
                                .fixedSize(horizontal: true, vertical: false)

                            Text(L10n.Registration.subtitle)
                                .font(.body2)
                                .foregroundStyle(Color.Material.Text.sub)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: UIConstants.Spacing.medium) {
                                Text(L10n.Registration.alreadyHaveAccount)
                                    .font(.body2)
                                    .foregroundStyle(Color.Material.Text.main)

                                Button {
                                    router.showScreen(.push) { _ in
                                        LoginScreen(viewModel: .init(appEnv: env))
                                    }
                                } label: {
                                    Text(L10n.Registration.signIn)
                                        .font(.body2)
                                        .underline()
                                        .foregroundStyle(Color.Material.Text.sub)
                                        .contentShape(Rectangle())
                                }
                            }
                        }

                        // fields
                        LazyVStack(spacing: UIConstants.Input.externalPadding) {
                            // server
                            // SharedInputView(
                            //     header: L10n.Registration.Server.label
                            // ) {
                            //     UniversalInputCollection.DropDownMenu(
                            //         prompt: L10n.Registration.Server.label,
                            //         elements: availableServers,
                            //         selected: $selectedServer,
                            //         focus: $focus,
                            //         fieldType: .server
                            //     )
                            // }

                            // manual server
                            // if selectedServer == customServerSentinel {
                            //     SharedInputView(
                            //         header: L10n.Registration.ManualServer.label,
                            //         info: L10n.Registration.ManualServer.requirements
                            //     ) {
                            //         UniversalInputCollection.TextField(
                            //             prompt: L10n.Registration.ManualServer.hint,
                            //             text: $customServer,
                            //             focus: $focus,
                            //             fieldType: .customServer,
                            //             contentType: .URL,
                            //             keyboardType: .URL,
                            //             submitLabel: .next,
                            //             error: $customServerError,
                            //             action: {
                            //                 focus = .username
                            //             }
                            //         )
                            //         .onChange(of: customServer) { _, server in
                            //             validate(field: .customServer, value: server)
                            //         }
                            //     }
                            // }

                            // username
                            SharedInputView(
                                header: L10n.Registration.Username.label,
                                info: L10n.Registration.Username.requirements
                            ) {
                                UniversalInputCollection.TextField(
                                    prompt: L10n.Registration.Username.hint,
                                    text: $viewModel.username,
                                    focus: $focus,
                                    fieldType: .username,
                                    contentType: .username,
                                    keyboardType: .default,
                                    submitLabel: .next,
                                    error: $viewModel.usernameError,
                                    action: {
                                        focus = .password
                                    }
                                )
                                .id(Field.username)
                                .onChange(of: viewModel.username) { _, _ in
                                    viewModel.validateUsername()
                                }
                            }

                            // password
                            SharedInputView(
                                header: L10n.Registration.Password.label,
                                info: L10n.Registration.Password.requirements
                            ) {
                                UniversalInputCollection.SecureField(
                                    prompt: L10n.Registration.Password.hint,
                                    text: $viewModel.password,
                                    focus: $focus,
                                    fieldType: .password,
                                    submitLabel: .next,
                                    error: $viewModel.passwordError,
                                    isNewPassword: true,
                                    action: {
                                        focus = .confirmPassword
                                    }
                                )
                                .id(Field.password)
                                .onChange(of: viewModel.password) { _, _ in
                                    viewModel.validatePassword()
                                    viewModel.validateConfirmPassword()
                                }
                            }

                            // confirm password
                            SharedInputView(
                                header: L10n.Registration.ConfirmPassword.label
                            ) {
                                UniversalInputCollection.SecureField(
                                    prompt: L10n.Registration.ConfirmPassword.hint,
                                    text: $viewModel.confirmPassword,
                                    focus: $focus,
                                    fieldType: .confirmPassword,
                                    submitLabel: .done,
                                    error: $viewModel.confirmPasswordError,
                                    isNewPassword: true,
                                    action: {
                                        focus = nil
                                    }
                                )
                                .id(Field.confirmPassword)
                                .onChange(of: viewModel.confirmPassword) { _, _ in
                                    viewModel.validateConfirmPassword()
                                }
                            }

                            // captcha
                            // if let captchaImageUrl {
                            //     SharedInputView(
                            //         header: L10n.Registration.Captcha.label
                            //     ) {
                            //         CaptchaView(
                            //             imageUrl: captchaImageUrl
                            //         )
                            //
                            //         UniversalInputCollection.TextField(
                            //             prompt: L10n.Registration.Captcha.hint,
                            //             text: $captcha,
                            //             focus: $focus,
                            //             fieldType: .captcha,
                            //             contentType: .oneTimeCode,
                            //             keyboardType: .default,
                            //             submitLabel: .done,
                            //             error: $captchaError,
                            //             action: {
                            //                 focus = nil
                            //             }
                            //         )
                            //         .id(Field.captcha)
                            //     }
                            // }
                        }

                        // main button
                        Button {
                            Task {
                                await viewModel.tryRegister()
                            }
                        } label: {
                            Text(L10n.Registration.btn)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        // .disabled(!inputValid)
                        .padding(.top)

                        Spacer()
                    }
                }
                .padding(.horizontal, UIConstants.Padding.default)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollTarget)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 50) }
            // .onChange(of: focus) { _, field in
            //     guard let field else { return }
            //     var transaction = Transaction()
            //     transaction.disablesAnimations = true
            //     withTransaction(transaction) { scrollTarget = field }
            // }
        }
        // .skeleton { registerStep == .inProgress }
        .navigationBarBackButtonHidden()
        // .navigationBarTitleDisplayMode(.inline)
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
        // .task {
        //     for await state in await appStore.stateStream() {
        //         registerStep = state.registration.registrationStep
        //         availableServers = state.registration.availableServers + [customServerSentinel]
        //     }
        // }
        // .onChange(of: registerStep) { _, newStep in
        //     if case .error(let field, let message) = newStep {
        //         setError(field: field, error: message)
        //     } else if case .captchaRequired(let imageUrl) = newStep {
        //         focus = .captcha
        //         captchaImageUrl = imageUrl
        //     } else if case .failure(let message) = newStep {
        //         password = ""
        //         confirmPassword = ""
        //         captcha = ""
        //         captchaImageUrl = nil
        //         router.showAlert(
        //             .alert,
        //             title: L10n.Global.Error.title,
        //             subtitle: message
        //         ) {}
        //     }
        // }
    }
}

// // swiftlint:disable:next type_body_length
// struct RegistrationScreen: View {
//     @Environment(\.router) private var router
//     @FocusState private var focus: Field?
//     @State private var scrollTarget: Field?
//     @StateObject private var viewModel: RegistrationViewModel
//
//     enum Field: Hashable {
//         case server
//         case customServer
//         case username
//         case password
//         case confirmPassword
//         case captcha
//     }
//
//     init(viewModel: RegistrationViewModel) {
//         _viewModel = StateObject(wrappedValue: viewModel)
//     }
//
//     var body: some View {
//         VStack {
//             ScrollView {
//                 VStack(spacing: UIConstants.defaultPadding) {
//                     VStack(alignment: .center, spacing: 32) {
//                         titleBlock
//                         fieldsBlock
//                         submitButton
//                         Spacer()
//                     }
//                 }
//                 .padding(.horizontal, UIConstants.defaultPadding)
//                 .scrollTargetLayout()
//             }
//             .scrollPosition(id: $scrollTarget)
//             .ignoresSafeArea(.keyboard, edges: .bottom)
//             .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 50) }
//             .onChange(of: focus) { _, field in
//                 guard let field else { return }
//                 var transaction = Transaction()
//                 transaction.disablesAnimations = true
//                 withTransaction(transaction) { scrollTarget = field }
//             }
//         }
//         .skeleton { viewModel.isLoading }
//         .disabled(viewModel.isLoading && viewModel.certificatePrompt == nil)
//         .navigationBarBackButtonHidden()
//         .navigationBarTitleDisplayMode(.inline)
//         .toolbar {
//             SharedNavBarButton(
//                 placement: .navigation,
//                 image: Image(systemName: "chevron.left"),
//                 action: {
//                     Task {
//                         await viewModel.cancel()
//                         router.dismissScreen()
//                     }
//                 },
//                 isEnabled: !viewModel.isLoading
//             )
//         }
//         .toolbarBackground(.hidden, for: .navigationBar)
//         .background(Color.Material.Background.light.ignoresSafeArea())
//         .contentShape(Rectangle())
//         .onTapGesture { focus = nil }
//         .sheet(item: $viewModel.certificatePrompt) { prompt in
//             CertificateApprovalSheet(
//                 prompt: prompt,
//                 approve: {
//                     Task { await viewModel.approveCertificate() }
//                 },
//                 reject: {
//                     Task { await viewModel.rejectCertificate() }
//                 }
//             )
//         }
//         .alert(
//             L10n.Global.error,
//             isPresented: Binding(
//                 get: { viewModel.errorText != nil },
//                 set: { isPresented in
//                     if !isPresented {
//                         viewModel.errorText = nil
//                     }
//                 }
//             )
//         ) {
//             Button(L10n.Global.ok, role: .cancel) {}
//         } message: {
//             Text(viewModel.errorText ?? "")
//         }
//         .onAppear { focus = .username }
//         .onChange(of: viewModel.captchaState) { _, captchaState in
//             if captchaState != nil {
//                 focus = .captcha
//             }
//         }
//         .onDisappear {
//             Task { await viewModel.cancel() }
//         }
//     }
//
//     private var titleBlock: some View {
//         VStack(spacing: UIConstants.defaultSpacing) {
//             Text(L10n.Registration.title)
//                 .font(.head1semibold)
//                 .foregroundStyle(Color.Material.Text.main)
//                 .fixedSize(horizontal: true, vertical: false)
//
//             Text(L10n.Registration.subtitle)
//                 .font(.body2)
//                 .foregroundStyle(Color.Material.Text.sub)
//                 .multilineTextAlignment(.center)
//                 .fixedSize(horizontal: false, vertical: true)
//
//             HStack(spacing: UIConstants.mediumSpacing) {
//                 Text(L10n.Registration.alreadyHaveAccount)
//                     .font(.body2)
//                     .foregroundStyle(Color.Material.Text.main)
//
//                 Button {
//                     router.dismissScreen()
//                 } label: {
//                     Text(L10n.Registration.signIn)
//                         .font(.body2)
//                         .underline()
//                         .foregroundStyle(Color.Material.Text.sub)
//                         .contentShape(Rectangle())
//                 }
//             }
//         }
//     }
//
//     private var fieldsBlock: some View {
//         LazyVStack(spacing: UIConstants.inputExternalPadding) {
//             SharedInputView(header: L10n.Registration.Server.label) {
//                 UniversalInputCollection.DropDownMenu(
//                     prompt: L10n.Registration.Server.label,
//                     elements: viewModel.availableServers,
//                     selected: $viewModel.selectedServer,
//                     focus: $focus,
//                     fieldType: .server
//                 )
//                 .onChange(of: viewModel.selectedServer) { _, _ in
//                     if viewModel.isManualServer {
//                         focus = .customServer
//                     } else {
//                         viewModel.customServerError = nil
//                     }
//                 }
//             }
//
//             if viewModel.isManualServer {
//                 SharedInputView(
//                     header: L10n.Registration.ManualServer.label,
//                     info: L10n.Registration.ManualServer.requirements
//                 ) {
//                     UniversalInputCollection.TextField(
//                         prompt: L10n.Registration.ManualServer.hint,
//                         text: $viewModel.customServer,
//                         focus: $focus,
//                         fieldType: .customServer,
//                         contentType: .URL,
//                         keyboardType: .URL,
//                         submitLabel: .next,
//                         error: $viewModel.customServerError,
//                         action: { focus = .username }
//                     )
//                     .id(Field.customServer)
//                     .onChange(of: viewModel.customServer) { _, _ in
//                         viewModel.validateCustomServer()
//                     }
//                 }
//             }
//
//             SharedInputView(
//                 header: L10n.Registration.Username.label,
//                 info: L10n.Registration.Username.requirements
//             ) {
//                 UniversalInputCollection.TextField(
//                     prompt: L10n.Registration.Username.hint,
//                     text: $viewModel.username,
//                     focus: $focus,
//                     fieldType: .username,
//                     contentType: .username,
//                     keyboardType: .default,
//                     submitLabel: .next,
//                     error: $viewModel.usernameError,
//                     action: { focus = .password }
//                 )
//                 .id(Field.username)
//                 .onChange(of: viewModel.username) { _, _ in
//                     viewModel.validateUsername()
//                 }
//             }
//
//             SharedInputView(
//                 header: L10n.Registration.Password.label,
//                 info: L10n.Registration.Password.requirements
//             ) {
//                 UniversalInputCollection.SecureField(
//                     prompt: L10n.Registration.Password.hint,
//                     text: $viewModel.password,
//                     focus: $focus,
//                     fieldType: .password,
//                     submitLabel: .next,
//                     error: $viewModel.passwordError,
//                     isNewPassword: true,
//                     action: { focus = .confirmPassword }
//                 )
//                 .id(Field.password)
//                 .onChange(of: viewModel.password) { _, _ in
//                     viewModel.validatePassword()
//                 }
//             }
//
//             SharedInputView(header: L10n.Registration.ConfirmPassword.label) {
//                 UniversalInputCollection.SecureField(
//                     prompt: L10n.Registration.ConfirmPassword.hint,
//                     text: $viewModel.confirmPassword,
//                     focus: $focus,
//                     fieldType: .confirmPassword,
//                     submitLabel: .done,
//                     error: $viewModel.confirmPasswordError,
//                     isNewPassword: true,
//                     action: { focus = nil }
//                 )
//                 .id(Field.confirmPassword)
//                 .onChange(of: viewModel.confirmPassword) { _, _ in
//                     viewModel.validateConfirmPassword()
//                 }
//             }
//
//             if let captchaState = viewModel.captchaState {
//                 SharedInputView(header: L10n.Registration.captcha.label) {
//                     CaptchaView(captchaState: captchaState) {
//                         Task { await viewModel.reloadCaptcha() }
//                     }
//
//                     UniversalInputCollection.TextField(
//                         prompt: L10n.Registration.captcha.hint,
//                         text: $viewModel.captcha,
//                         focus: $focus,
//                         fieldType: .captcha,
//                         contentType: .oneTimeCode,
//                         keyboardType: .default,
//                         submitLabel: .done,
//                         error: $viewModel.captchaError,
//                         action: { focus = nil }
//                     )
//                     .id(Field.captcha)
//                 }
//             }
//         }
//     }
//
//     private var submitButton: some View {
//         Button {
//             focus = nil
//             Task { await viewModel.submit() }
//         } label: {
//             Text(L10n.Registration.btn)
//         }
//         .buttonStyle(PrimaryButtonStyle())
//         .disabled(viewModel.isLoading || !viewModel.isInputValid)
//         .padding(.top)
//     }
// }
//
// private struct CaptchaView: View {
//     let captchaState: RegistrationCaptchaState
//     let refresh: () -> Void
//
//     var body: some View {
//         HStack {
//             image
//             Spacer()
//             refreshButton
//         }
//     }
//
//     @ViewBuilder
//     private var image: some View {
//         if let imageData = captchaState.imageData, let uiImage = UIImage(data: imageData) {
//             Image(uiImage: uiImage)
//                 .resizable()
//                 .aspectRatio(contentMode: .fit)
//                 .frame(height: 60)
//         } else if let imageURL = captchaState.imageURL {
//             AsyncImage(url: imageURL) { image in
//                 image
//                     .resizable()
//                     .aspectRatio(contentMode: .fit)
//                     .frame(height: 60)
//             } placeholder: {
//                 placeholder
//             }
//         } else if let fallbackURL = captchaState.fallbackURL {
//             Link(L10n.Registration.Challenge.fallback, destination: fallbackURL)
//                 .font(.body2)
//                 .foregroundStyle(Color.Material.Elements.active)
//         } else {
//             placeholder
//         }
//     }
//
//     private var placeholder: some View {
//         Rectangle()
//             .foregroundStyle(Color.Material.Elements.inactive)
//             .frame(width: 120, height: 60)
//             .skeleton { true }
//     }
//
//     private var refreshButton: some View {
//         Button {
//             refresh()
//         } label: {
//             HStack(spacing: UIConstants.defaultSpacing) {
//                 Image(systemName: "arrow.circlepath")
//                     .frame(width: 44, height: 44)
//
//                 Text(L10n.Registration.captcha.refresh)
//                     .font(.body2)
//             }
//             .foregroundStyle(Color.Material.Elements.active)
//         }
//     }
// }

// ========================================================================
// import SwiftUI
//
// // swiftlint:disable:next type_body_length
// struct RegistrationScreen: View {
//     @Environment(\.router) var router
//
//     enum Field {
//         case server
//         case customServer
//         case username
//         case password
//         case confirmPassword
//         case captcha
//     }
//
//     @FocusState private var focus: Field?
//     @State private var scrollTarget: Field?
//
//     @State private var registerStep = RegistrationState.Step.idle
//
//     @State private var selectedServer: Server?
//     @State private var availableServers: [Server] = []
//     private let customServerSentinel: Server = .init(serverId: "custom", name: L10n.Registration.Server.manual)
//
//     @State private var customServer: String = ""
//     @State private var username: String = ""
//     @State private var password: String = ""
//     @State private var confirmPassword: String = ""
//     @State private var captchaImageUrl: URL?
//     @State private var captcha: String = ""
//
//     @State private var customServerError: String?
//     @State private var usernameError: String?
//     @State private var passwordError: String?
//     @State private var confirmPasswordError: String?
//     @State private var captchaError: String?
//
//     var body: some View {
//         VStack {
//             ScrollView {
//                 VStack(spacing: UIConstants.defaultPadding) {
//                     // content
//                     VStack(alignment: .center, spacing: 32) {
//                         // texts
//                         VStack(spacing: UIConstants.defaultSpacing) {
//                             Text(L10n.Registration.title)
//                                 .font(.head1semibold)
//                                 .foregroundStyle(Color.Material.Text.main)
//                                 .fixedSize(horizontal: true, vertical: false)
//
//                             Text(L10n.Registration.subtitle)
//                                 .font(.body2)
//                                 .foregroundStyle(Color.Material.Text.sub)
//                                 .multilineTextAlignment(.center)
//                                 .fixedSize(horizontal: false, vertical: true)
//
//                             HStack(spacing: UIConstants.mediumSpacing) {
//                                 Text(L10n.Registration.alreadyHaveAccount)
//                                     .font(.body2)
//                                     .foregroundStyle(Color.Material.Text.main)
//
//                                 Button {
//                                     router.showScreen(.push) { _ in
//                                         LoginScreen()
//                                     }
//                                 } label: {
//                                     Text(L10n.Registration.signIn)
//                                         .font(.body2)
//                                         .underline()
//                                         .foregroundStyle(Color.Material.Text.sub)
//                                         .contentShape(Rectangle())
//                                 }
//                             }
//                         }
//
//                         // fields
//                         LazyVStack(spacing: UIConstants.inputExternalPadding) {
//                             // server
//                             SharedInputView(
//                                 header: L10n.Registration.Server.label
//                             ) {
//                                 UniversalInputCollection.DropDownMenu(
//                                     prompt: L10n.Registration.Server.label,
//                                     elements: availableServers,
//                                     selected: $selectedServer,
//                                     focus: $focus,
//                                     fieldType: .server
//                                 )
//                             }
//
//                             // manual server
//                             if selectedServer == customServerSentinel {
//                                 SharedInputView(
//                                     header: L10n.Registration.ManualServer.label,
//                                     info: L10n.Registration.ManualServer.requirements
//                                 ) {
//                                     UniversalInputCollection.TextField(
//                                         prompt: L10n.Registration.ManualServer.hint,
//                                         text: $customServer,
//                                         focus: $focus,
//                                         fieldType: .customServer,
//                                         contentType: .URL,
//                                         keyboardType: .URL,
//                                         submitLabel: .next,
//                                         error: $customServerError,
//                                         action: {
//                                             focus = .username
//                                         }
//                                     )
//                                     .onChange(of: customServer) { _, server in
//                                         validate(field: .customServer, value: server)
//                                     }
//                                 }
//                             }
//
//                             // username
//                             SharedInputView(
//                                 header: L10n.Registration.Username.label,
//                                 info: L10n.Registration.Username.requirements
//                             ) {
//                                 UniversalInputCollection.TextField(
//                                     prompt: L10n.Registration.Username.hint,
//                                     text: $username,
//                                     focus: $focus,
//                                     fieldType: .username,
//                                     contentType: .username,
//                                     keyboardType: .default,
//                                     submitLabel: .next,
//                                     error: $usernameError,
//                                     action: {
//                                         focus = .password
//                                     }
//                                 )
//                                 .id(Field.username)
//                                 .onChange(of: username) { _, username in
//                                     validate(field: .username, value: username)
//                                 }
//                             }
//
//                             // password
//                             SharedInputView(
//                                 header: L10n.Registration.Password.label,
//                                 info: L10n.Registration.Password.requirements
//                             ) {
//                                 UniversalInputCollection.SecureField(
//                                     prompt: L10n.Registration.Password.hint,
//                                     text: $password,
//                                     focus: $focus,
//                                     fieldType: .password,
//                                     submitLabel: .next,
//                                     error: $passwordError,
//                                     isNewPassword: true,
//                                     action: {
//                                         focus = .confirmPassword
//                                     }
//                                 )
//                                 .id(Field.password)
//                                 .onChange(of: password) { _, password in
//                                     validate(field: .password, value: password)
//                                     validate(field: .confirmPassword, value: confirmPassword)
//                                 }
//                             }
//
//                             // confirm password
//                             SharedInputView(
//                                 header: L10n.Registration.ConfirmPassword.label
//                             ) {
//                                 UniversalInputCollection.SecureField(
//                                     prompt: L10n.Registration.ConfirmPassword.hint,
//                                     text: $confirmPassword,
//                                     focus: $focus,
//                                     fieldType: .confirmPassword,
//                                     submitLabel: .done,
//                                     error: $confirmPasswordError,
//                                     isNewPassword: true,
//                                     action: {
//                                         focus = nil
//                                     }
//                                 )
//                                 .id(Field.confirmPassword)
//                                 .onChange(of: confirmPassword) { _, confirmPassword in
//                                     validate(field: .confirmPassword, value: confirmPassword)
//                                 }
//                             }
//
//                             // captcha
//                             if let captchaImageUrl {
//                                 SharedInputView(
//                                     header: L10n.Registration.Captcha.label
//                                 ) {
//                                     CaptchaView(
//                                         imageUrl: captchaImageUrl
//                                     )
//
//                                     UniversalInputCollection.TextField(
//                                         prompt: L10n.Registration.Captcha.hint,
//                                         text: $captcha,
//                                         focus: $focus,
//                                         fieldType: .captcha,
//                                         contentType: .oneTimeCode,
//                                         keyboardType: .default,
//                                         submitLabel: .done,
//                                         error: $captchaError,
//                                         action: {
//                                             focus = nil
//                                         }
//                                     )
//                                     .id(Field.captcha)
//                                 }
//                             }
//                         }
//
//                         Button {
//                             register()
//                         } label: {
//                             Text(L10n.Registration.btn)
//                         }
//                         .buttonStyle(PrimaryButtonStyle())
//                         .disabled(!inputValid)
//                         .padding(.top)
//
//                         Spacer()
//                     }
//                 }
//                 .padding(.horizontal, UIConstants.defaultPadding)
//                 .scrollTargetLayout()
//             }
//             .scrollPosition(id: $scrollTarget)
//             .ignoresSafeArea(.keyboard, edges: .bottom)
//             .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 50) }
//             .onChange(of: focus) { _, field in
//                 guard let field else { return }
//                 var transaction = Transaction()
//                 transaction.disablesAnimations = true
//                 withTransaction(transaction) { scrollTarget = field }
//             }
//         }
//         .skeleton { registerStep == .inProgress }
//         .navigationBarBackButtonHidden()
//         .navigationBarBackButtonHidden()
//         .navigationBarTitleDisplayMode(.inline)
//         .toolbar {
//             SharedNavBarButton(
//                 placement: .navigation,
//                 image: Image(systemName: "chevron.left")
//             ) {
//                 router.dismissScreen()
//             }
//         }
//         .toolbarBackground(.hidden, for: .navigationBar)
//         .background(
//             Color.Material.Background.light
//                 .ignoresSafeArea()
//         )
//         .task {
//             for await state in await appStore.stateStream() {
//                 registerStep = state.registration.registrationStep
//                 availableServers = state.registration.availableServers + [customServerSentinel]
//             }
//         }
//         .onChange(of: registerStep) { _, newStep in
//             if case .error(let field, let message) = newStep {
//                 setError(field: field, error: message)
//             } else if case .captchaRequired(let imageUrl) = newStep {
//                 focus = .captcha
//                 captchaImageUrl = imageUrl
//             } else if case .failure(let message) = newStep {
//                 password = ""
//                 confirmPassword = ""
//                 captcha = ""
//                 captchaImageUrl = nil
//                 router.showAlert(
//                     .alert,
//                     title: L10n.Global.Error.title,
//                     subtitle: message
//                 ) {}
//             }
//         }
//     }
//
//     private var inputValid: Bool {
//         let serverOK = !serverHost.isEmpty && customServerError == nil
//         let userOK = !username.isEmpty && usernameError == nil
//         let passOK = !password.isEmpty && passwordError == nil
//         let confirmOK = !confirmPassword.isEmpty && confirmPasswordError == nil
//         return serverOK && userOK && passOK && confirmOK
//     }
//
//     private var serverHost: String {
//         customServer.isEmpty ? selectedServer?.name ?? "" : customServer
//     }
//
//     private func validate(field: Field, value: String) {
//         guard !value.isEmpty else { return }
//
//         Task {
//             if field == .confirmPassword {
//                 await appStore.send(
//                     .registration(
//                         .validatePassword(
//                             password: password,
//                             confirmation: value
//                         )
//                     )
//                 )
//             } else {
//                 await appStore.send(
//                     .registration(
//                         .validate(
//                             field: field,
//                             value: value
//                         )
//                     )
//                 )
//             }
//         }
//     }
//
//     private func setError(field: Field, error: String?) {
//         switch field {
//         case .server:
//             break
//
//         case .customServer:
//             customServerError = error
//
//         case .username:
//             usernameError = error
//
//         case .password:
//             passwordError = error
//
//         case .confirmPassword:
//             confirmPasswordError = error
//
//         case .captcha:
//             captchaError = error
//             captcha = ""
//         }
//     }
//
//     private func register() {
//         focus = nil
//
//         Task {
//             if !captcha.isEmpty {
//                 await appStore.send(.registration(.validateCaptcha(code: captcha)))
//             } else {
//                 let form = Registration(
//                     server: serverHost,
//                     username: username,
//                     password: password
//                 )
//                 await appStore.send(.registration(.submit(form: form)))
//             }
//         }
//     }
// }
//
// private struct CaptchaView: View {
//     let imageUrl: URL
//
//     var body: some View {
//         HStack {
//             AsyncImage(url: imageUrl) { image in
//                 image
//                     .resizable()
//                     .aspectRatio(contentMode: .fit)
//                     .frame(height: 60)
//             } placeholder: {
//                 Rectangle()
//                     .foregroundStyle(Color.Material.Elements.inactive)
//                     .frame(width: 120, height: 60)
//                     .skeleton { true }
//             }
//
//             Spacer()
//
//             Button {
//                 Task {
//                     await appStore.send(.registration(.reloadCaptcha))
//                 }
//             } label: {
//                 HStack(spacing: UIConstants.defaultSpacing) {
//                     Image(systemName: "arrow.circlepath")
//                         .frame(width: 44, height: 44)
//
//                     Text(L10n.Registration.Captcha.refresh)
//                         .font(.body2)
//                 }
//                 .foregroundStyle(Color.Material.Elements.active)
//             }
//         }
//     }
// swiftlint:disable:next file_length
// }
