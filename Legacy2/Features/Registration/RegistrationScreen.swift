import another_xmpp
import SwiftfulRouting
import SwiftUI

struct RegistrationScreen: View {
    @Environment(\.router) private var router
    @FocusState private var focus: Field?
    @StateObject private var viewModel: RegistrationViewModel

    init(viewModel: RegistrationViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .center, spacing: 32) {
                Image.logo
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 120, height: 120)

                titleBlock

                if viewModel.challenge == nil {
                    initialInputBlock
                } else {
                    challengeBlock
                }
            }
            .padding(.horizontal, UIConstants.defaultPadding)
            .padding(.bottom, UIConstants.defaultPadding)
        }
        .disabled(viewModel.isLoading && viewModel.certificatePrompt == nil)
        .opacity(viewModel.isLoading ? 0.55 : 1)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    Task {
                        await viewModel.cancel()
                        router.dismissScreen()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .resizable()
                        .scaledToFit()
                        .symbolRenderingMode(.hierarchical)
                        .frame(height: 20, alignment: .center)
                        .padding(6)
                        .contentShape(Circle())
                }
                .disabled(viewModel.isLoading)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .contentShape(Rectangle())
        .onTapGesture {
            focus = nil
        }
        .sheet(item: $viewModel.certificatePrompt) { prompt in
            CertificateApprovalSheet(
                prompt: prompt,
                approve: {
                    Task {
                        await viewModel.approveCertificate()
                    }
                },
                reject: {
                    Task {
                        await viewModel.rejectCertificate()
                    }
                }
            )
        }
        .alert(
            L10n.Global.error,
            isPresented: Binding(
                get: { viewModel.errorText != nil },
                set: { isPresented in
                    if !isPresented {
                        viewModel.errorText = nil
                    }
                }
            )
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        } message: {
            Text(viewModel.errorText ?? "")
        }
        .onAppear {
            focus = .server
        }
        .onDisappear {
            Task {
                await viewModel.cancel()
            }
        }
    }

    private var titleBlock: some View {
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
    }

    private var initialInputBlock: some View {
        VStack(spacing: UIConstants.inputExternalPadding) {
            AuthInputField(
                header: L10n.Registration.Server.label,
                prompt: L10n.Registration.Server.hint,
                text: $viewModel.serverText,
                focus: $focus,
                field: .server,
                contentType: .URL,
                keyboardType: .URL,
                submitLabel: .next,
                isSecure: false
            ) {
                focus = .username
            }

            AuthInputField(
                header: L10n.Registration.Username.label,
                prompt: L10n.Registration.Username.hint,
                text: $viewModel.username,
                focus: $focus,
                field: .username,
                contentType: .username,
                keyboardType: .emailAddress,
                submitLabel: .next,
                isSecure: false
            ) {
                focus = .password
            }

            AuthInputField(
                header: L10n.Registration.Password.label,
                prompt: L10n.Registration.Password.hint,
                text: $viewModel.password,
                focus: $focus,
                field: .password,
                contentType: .newPassword,
                keyboardType: .default,
                submitLabel: .next,
                isSecure: true
            ) {
                focus = .confirmation
            }

            AuthInputField(
                header: L10n.Registration.ConfirmPassword.label,
                prompt: L10n.Registration.ConfirmPassword.hint,
                text: $viewModel.confirmation,
                focus: $focus,
                field: .confirmation,
                contentType: .newPassword,
                keyboardType: .default,
                submitLabel: .go,
                isSecure: true
            ) {
                focus = nil
                Task {
                    await viewModel.register()
                }
            }

            Button {
                focus = nil
                Task {
                    await viewModel.register()
                }
            } label: {
                Text(L10n.Registration.btn)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!viewModel.isInitialInputValid || viewModel.isLoading)
        }
    }

    private var challengeBlock: some View {
        VStack(alignment: .leading, spacing: UIConstants.inputExternalPadding) {
            VStack(alignment: .leading, spacing: UIConstants.defaultSpacing) {
                if let challengeTitle = viewModel.challengeTitle, !challengeTitle.isEmpty {
                    Text(challengeTitle)
                        .font(.head2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                } else {
                    Text(L10n.Registration.Challenge.title)
                        .font(.head2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                }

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
            }

            ForEach(viewModel.dataFormFields.indices, id: \.self) { index in
                dataFormField(viewModel.dataFormFields[index])
            }

            ForEach(viewModel.legacyFields.indices, id: \.self) { index in
                legacyField(viewModel.legacyFields[index])
            }

            Button {
                focus = nil
                Task {
                    await viewModel.submitChallenge()
                }
            } label: {
                Text(L10n.Registration.Challenge.btn)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!viewModel.isChallengeInputValid || viewModel.isLoading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func dataFormField(_ field: DataFormField) -> some View {
        if let variable = field.variable {
            captchaImage(for: field)

            switch field.effectiveType {
            case .boolean:
                Toggle(fieldTitle(field), isOn: booleanBinding(for: variable))
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)

            case .listSingle:
                Picker(fieldTitle(field), selection: textBinding(for: variable)) {
                    ForEach(field.options, id: \.value) { option in
                        Text(option.label ?? option.value)
                            .tag(option.value)
                    }
                }
                .pickerStyle(.menu)

            case .textPrivate:
                AuthInputField(
                    header: fieldTitle(field),
                    prompt: field.description ?? "",
                    text: textBinding(for: variable),
                    focus: $focus,
                    field: .challenge(variable),
                    contentType: nil,
                    keyboardType: .default,
                    submitLabel: .next,
                    isSecure: true
                ) {}

            default:
                AuthInputField(
                    header: fieldTitle(field),
                    prompt: field.description ?? "",
                    text: textBinding(for: variable),
                    focus: $focus,
                    field: .challenge(variable),
                    contentType: nil,
                    keyboardType: .default,
                    submitLabel: .next,
                    isSecure: false
                ) {}
            }
        }
    }

    private func legacyField(_ field: LegacyRegistrationField) -> some View {
        AuthInputField(
            header: field.name,
            prompt: "",
            text: textBinding(for: field.name),
            focus: $focus,
            field: .challenge(field.name),
            contentType: nil,
            keyboardType: .default,
            submitLabel: .next,
            isSecure: field.name.lowercased().contains("password")
        ) {}
    }

    private func textBinding(for key: String) -> Binding<String> {
        Binding(
            get: { viewModel.challengeValues[key, default: ""] },
            set: { viewModel.challengeValues[key] = $0 }
        )
    }

    private func booleanBinding(for key: String) -> Binding<Bool> {
        Binding(
            get: {
                let value = viewModel.challengeValues[key, default: ""].lowercased()
                return value == "1" || value == "true"
            },
            set: { viewModel.challengeValues[key] = $0 ? "1" : "0" }
        )
    }

    private func fieldTitle(_ field: DataFormField) -> String {
        if let label = field.label, !label.isEmpty {
            return label
        }

        return field.variable ?? L10n.Registration.Challenge.field
    }

    @ViewBuilder
    private func captchaImage(for field: DataFormField) -> some View {
        if let imageData = viewModel.imageData(for: field), let image = UIImage(data: imageData) {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius))
        } else if let imageURL = viewModel.imageURL(for: field) {
            AsyncImage(url: imageURL) { phase in
                switch phase {
                case let .success(image):
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius))

                case .failure:
                    EmptyView()

                case .empty:
                    ProgressView()
                        .frame(maxWidth: .infinity)

                @unknown default:
                    EmptyView()
                }
            }
        }
    }
}

private extension RegistrationScreen {
    enum Field: Hashable {
        case server
        case username
        case password
        case confirmation
        case challenge(String)
    }
}
