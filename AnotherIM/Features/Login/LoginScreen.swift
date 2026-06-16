import SwiftfulRouting
import SwiftUI

struct LoginScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var services: AppServices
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
        .disabled(viewModel.isLoading && viewModel.certificatePrompt == nil)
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
                        RegistrationScreen(
                            viewModel: RegistrationViewModel(services: services)
                        )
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
            AuthInputField(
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

            AuthInputField(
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
