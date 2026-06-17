import SwiftfulRouting
import SwiftUI
import UIKit

// swiftlint:disable:next type_body_length
struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @StateObject private var viewModel: RegistrationViewModel

    enum Field: Hashable {
        case server
        case customServer
        case username
        case password
        case confirmPassword
        case challenge(String)
    }

    @FocusState private var focus: Field?
    @State private var scrollTarget: Field?

    init(viewModel: RegistrationViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack {
            ScrollView {
                VStack(spacing: UIConstants.defaultPadding) {
                    VStack(alignment: .center, spacing: 32) {
                        // title block
                        VStack(spacing: UIConstants.defaultSpacing) {
                            Text(L10n.Registration.title)
                                .font(.head1semibold)
                                .foregroundStyle(Color.Material.Text.main)
                                .fixedSize(horizontal: true, vertical: false)

                            Text(L10n.Registration.subtitle)
                                .font(.body2)
                                .foregroundStyle(Color.Material.Text.sub)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)

                            HStack(spacing: UIConstants.mediumSpacing) {
                                Text(L10n.Registration.alreadyHaveAccount)
                                    .font(.body2)
                                    .foregroundStyle(Color.Material.Text.main)

                                Button {
                                    router.dismissScreen()
                                } label: {
                                    Text(L10n.Registration.signIn)
                                        .font(.body2)
                                        .underline()
                                        .foregroundStyle(Color.Material.Text.sub)
                                        .contentShape(Rectangle())
                                }
                            }
                        }

                        // fields block
                        LazyVStack(spacing: UIConstants.inputExternalPadding) {
                            if viewModel.challenge == nil {
                                initialFields
                            } else {
                                challengeFields
                            }
                        }

                        // submit button
                        Button {
                            focus = nil
                            if viewModel.challenge == nil {
                                Task { await viewModel.register() }
                            } else {
                                viewModel.submitChallenge()
                            }
                        } label: {
                            Text(viewModel.challenge == nil ? L10n.Registration.btn : L10n.Registration.Challenge.btn)
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(viewModel.isLoading || (viewModel.challenge == nil ? !viewModel.isInitialInputValid : !viewModel.isChallengeInputValid))
                        .padding(.top)

                        //
                        Spacer()
                    }
                }
                .padding(.horizontal, UIConstants.defaultPadding)
                .scrollTargetLayout()
            }
            .scrollPosition(id: $scrollTarget)
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 50) }
            .onChange(of: focus) { _, field in
                guard let field else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { scrollTarget = field }
            }
        }
        .skeleton { viewModel.isLoading }
        .disabled(viewModel.isLoading && viewModel.certificatePrompt == nil)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left"),
                action: {
                    Task {
                        await viewModel.cancel()
                        router.dismissScreen()
                    }
                },
                isEnabled: !viewModel.isLoading
            )
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .background(Color.Material.Background.light.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { focus = nil }
        .sheet(item: $viewModel.certificatePrompt) { prompt in
            CertificateApprovalSheet(
                prompt: prompt,
                approve: {
                    viewModel.approveCertificate()
                },
                reject: {
                    viewModel.rejectCertificate()
                }
            )
        }
        .alert(
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorText != nil },
                set: { if !$0 { viewModel.errorText = nil } }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorText ?? "")
        }
        .onAppear { focus = .username }
        .onDisappear {
            Task { await viewModel.cancel() }
        }
    }

    private var initialFields: some View {
        Group {
            SharedInputView(header: L10n.Registration.Server.label) {
                UniversalInputCollection.DropDownMenu(
                    prompt: L10n.Registration.Server.label,
                    elements: viewModel.availableServers,
                    selected: $viewModel.selectedServer,
                    focus: $focus,
                    fieldType: .server
                )
                .onChange(of: viewModel.selectedServer) { _, _ in
                    if viewModel.isManualServer {
                        focus = .customServer
                    } else {
                        viewModel.customServerError = nil
                    }
                }
            }

            if viewModel.isManualServer {
                SharedInputView(
                    header: L10n.Registration.ManualServer.label,
                    info: L10n.Registration.ManualServer.requirements
                ) {
                    UniversalInputCollection.TextField(
                        prompt: L10n.Registration.ManualServer.hint,
                        text: $viewModel.customServer,
                        focus: $focus,
                        fieldType: .customServer,
                        contentType: .URL,
                        keyboardType: .URL,
                        submitLabel: .next,
                        error: $viewModel.customServerError,
                        action: { focus = .username }
                    )
                    .id(Field.customServer)
                    .onChange(of: viewModel.customServer) { _, _ in
                        viewModel.validateCustomServer()
                    }
                }
            }

            textField(
                header: L10n.Registration.Username.label,
                info: L10n.Registration.Username.requirements,
                prompt: L10n.Registration.Username.hint,
                text: $viewModel.username,
                field: .username,
                error: $viewModel.usernameError,
                contentType: .username,
                keyboardType: .default,
                submitLabel: .next,
                action: { focus = .password },
                onChange: viewModel.validateUsername
            )

            secureField(
                header: L10n.Registration.Password.label,
                info: L10n.Registration.Password.requirements,
                prompt: L10n.Registration.Password.hint,
                text: $viewModel.password,
                field: .password,
                error: $viewModel.passwordError,
                submitLabel: .next,
                action: { focus = .confirmPassword },
                onChange: viewModel.validatePassword
            )

            secureField(
                header: L10n.Registration.ConfirmPassword.label,
                info: nil,
                prompt: L10n.Registration.ConfirmPassword.hint,
                text: $viewModel.confirmPassword,
                field: .confirmPassword,
                error: $viewModel.confirmPasswordError,
                submitLabel: .done,
                action: { focus = nil },
                onChange: viewModel.validateConfirmPassword
            )
        }
    }

    private var challengeFields: some View {
        Group {
            VStack(alignment: .leading, spacing: UIConstants.defaultSpacing) {
                Text(viewModel.challengeTitle)
                    .font(.head2semibold)
                    .foregroundStyle(Color.Material.Text.main)

                Text(L10n.Registration.Challenge.subtitle)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.sub)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(viewModel.challengeInstructions, id: \.self) { instruction in
                    Text(instruction)
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let fallbackURL = viewModel.fallbackURL {
                    Link(L10n.Registration.Challenge.fallback, destination: fallbackURL)
                        .font(.body2semibold)
                }

                if let challengeErrorText = viewModel.challengeErrorText {
                    Text(challengeErrorText)
                        .font(.body3)
                        .foregroundStyle(Color.Rainbow.red800)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            ForEach(viewModel.challengeFields) { field in
                challengeField(field)
            }
        }
    }

    private func challengeField(_ field: RegistrationChallengeField) -> some View {
        VStack(spacing: UIConstants.inputPadding) {
            captchaImage(field)

            if field.isSecure {
                SharedInputView(header: field.title) {
                    UniversalInputCollection.SecureField(
                        prompt: field.prompt,
                        text: challengeBinding(for: field.id),
                        focus: $focus,
                        fieldType: .challenge(field.id),
                        submitLabel: .next,
                        action: {}
                    )
                }
            } else {
                SharedInputView(header: field.title) {
                    UniversalInputCollection.TextField(
                        prompt: field.prompt,
                        text: challengeBinding(for: field.id),
                        focus: $focus,
                        fieldType: .challenge(field.id),
                        contentType: .oneTimeCode,
                        keyboardType: .default,
                        submitLabel: .next,
                        action: {}
                    )
                }
            }
        }
    }

    private func textField(
        header: String,
        info: String?,
        prompt: String,
        text: Binding<String>,
        field: Field,
        error: Binding<String?>,
        contentType: UITextContentType,
        keyboardType: UIKeyboardType,
        submitLabel: SubmitLabel,
        action: @escaping () -> Void,
        onChange: @escaping () -> Void
    ) -> some View {
        SharedInputView(header: header, info: info) {
            UniversalInputCollection.TextField(
                prompt: prompt,
                text: text,
                focus: $focus,
                fieldType: field,
                contentType: contentType,
                keyboardType: keyboardType,
                submitLabel: submitLabel,
                error: error,
                action: action
            )
            .id(field)
            .onChange(of: text.wrappedValue) { _, _ in onChange() }
        }
    }

    private func secureField(
        header: String,
        info: String?,
        prompt: String,
        text: Binding<String>,
        field: Field,
        error: Binding<String?>,
        submitLabel: SubmitLabel,
        action: @escaping () -> Void,
        onChange: @escaping () -> Void
    ) -> some View {
        SharedInputView(header: header, info: info) {
            UniversalInputCollection.SecureField(
                prompt: prompt,
                text: text,
                focus: $focus,
                fieldType: field,
                submitLabel: submitLabel,
                error: error,
                isNewPassword: true,
                action: action
            )
            .id(field)
            .onChange(of: text.wrappedValue) { _, _ in onChange() }
        }
    }

    private func challengeBinding(for key: String) -> Binding<String> {
        Binding(
            get: { viewModel.challengeValues[key, default: ""] },
            set: { viewModel.challengeValues[key] = $0 }
        )
    }

    @ViewBuilder
    private func captchaImage(_ field: RegistrationChallengeField) -> some View {
        if let imageData = field.imageData, let image = UIImage(data: imageData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius))
        } else if let imageURL = field.imageURL {
            AsyncImage(url: imageURL) { image in
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius))
            } placeholder: {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }
}
