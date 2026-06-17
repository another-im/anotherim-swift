import SwiftfulRouting
import SwiftUI

struct LoginScreen: View {
    @Environment(\.router) private var router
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
        VStack(alignment: .center, spacing: 32) {
            Image.logo
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 120, height: 120)

            titleBlock
            inputBlock
                .skeleton { viewModel.isLoading }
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
                        Text("Rega here!")
                        // RegistrationScreen(
                        //     viewModel: RegistrationViewModel(services: services)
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
    }

    private var inputBlock: some View {
        VStack(spacing: UIConstants.inputExternalPadding) {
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
