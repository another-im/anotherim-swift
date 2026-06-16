import SwiftfulRouting
import SwiftUI

struct LoginScreen: View {
    @Environment(\.router) private var router
    @FocusState private var focus: Field?
    @StateObject private var viewModel: LoginViewModel

    init(viewModel: LoginViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(alignment: .center, spacing: 32) {
            Image.logo
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 120, height: 120)

            titleBlock
            inputBlock
            Spacer()
        }
        .padding(.horizontal, UIConstants.defaultPadding)
        .disabled(viewModel.isLoading)
        .opacity(viewModel.isLoading ? 0.55 : 1)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    router.dismissScreen()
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
            focus = .userJid
        }
    }

    private var titleBlock: some View {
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

            HStack(spacing: UIConstants.mediumSpacing) {
                Text(L10n.Login.noAccount)
                    .font(.body2)
                    .foregroundStyle(Color.Material.Text.main)

                Button {
                    router.showScreen(.push) { _ in
                        RegistrationScreen()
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
    }

    private var inputBlock: some View {
        VStack(spacing: UIConstants.inputExternalPadding) {
            LoginInputField(
                header: L10n.Login.Label.jid,
                prompt: L10n.Login.Hint.jid,
                text: $viewModel.jidText,
                focus: $focus,
                field: .userJid,
                contentType: .emailAddress,
                keyboardType: .emailAddress,
                submitLabel: .next,
                isSecure: false
            ) {
                focus = .password
            }

            LoginInputField(
                header: L10n.Login.Label.password,
                prompt: L10n.Login.Hint.password,
                text: $viewModel.password,
                focus: $focus,
                field: .password,
                contentType: .password,
                keyboardType: .default,
                submitLabel: .go,
                isSecure: true
            ) {
                focus = nil
                Task {
                    await viewModel.login()
                }
            }

            Button {
                focus = nil
                Task {
                    await viewModel.login()
                }
            } label: {
                Text(L10n.Login.btn)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(!viewModel.isInputValid || viewModel.isLoading)
        }
    }
}

private extension LoginScreen {
    enum Field: Hashable {
        case userJid
        case password
    }
}

private struct LoginInputField<Field: Hashable>: View {
    let header: String
    let prompt: String
    @Binding var text: String
    var focus: FocusState<Field?>.Binding
    let field: Field
    let contentType: UITextContentType
    let keyboardType: UIKeyboardType
    let submitLabel: SubmitLabel
    let isSecure: Bool
    let action: () -> Void

    @State private var isRevealed = false

    var body: some View {
        VStack(spacing: UIConstants.inputPadding) {
            HStack(spacing: 0) {
                Text(header)
                    .font(.body2semibold)
                    .foregroundStyle(Color.Material.Text.main)
                    .frame(alignment: .leading)
                Spacer()
            }

            ZStack(alignment: .trailing) {
                ZStack(alignment: .leading) {
                    if text.isEmpty {
                        Text(prompt)
                            .font(.body2)
                            .foregroundStyle(Color.Material.Text.placeholder)
                            .padding(UIConstants.inputPadding)
                    }

                    inputView
                        .padding(.horizontal, UIConstants.inputPadding)
                }
                .frame(height: 48)
                .background {
                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                        .foregroundStyle(Color.Material.Background.dark)
                    RoundedRectangle(cornerRadius: UIConstants.defaultCornerRadius)
                        .stroke(Color.Material.Shape.lightBorder)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    focus.wrappedValue = field
                }

                if isSecure {
                    Button {
                        isRevealed.toggle()
                    } label: {
                        Image(systemName: isRevealed ? "eye" : "eye.slash.fill")
                            .foregroundStyle(Color.gray)
                            .padding(.horizontal, UIConstants.inputPadding)
                            .padding(.vertical, 14)
                            .contentShape(Rectangle())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var inputView: some View {
        if isSecure && !isRevealed {
            SecureField("", text: $text)
                .focused(focus, equals: field)
                .textContentType(contentType)
                .privacySensitive(true)
                .submitLabel(submitLabel)
                .onSubmit(action)
        } else {
            TextField("", text: $text)
                .focused(focus, equals: field)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled(true)
                .textContentType(contentType)
                .keyboardType(keyboardType)
                .submitLabel(submitLabel)
                .onSubmit(action)
        }
    }
}
