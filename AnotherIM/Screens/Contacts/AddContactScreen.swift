import SwiftUI

struct AddContactScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: AddContactViewModel
    private let onOpenSelfChat: @MainActor (BareJID) -> Void

    enum Field {
        case account
        case contact
    }

    @FocusState private var focus: Field?

    init(
        viewModel: AddContactViewModel,
        onOpenSelfChat: @escaping @MainActor (BareJID) -> Void
    ) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onOpenSelfChat = onOpenSelfChat
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 32) {
                // Explanation text
                Text(L10n.Contacts.Add.explanation)
                    .font(.body3)
                    .foregroundStyle(Color.Material.Text.sub)
                    .multilineTextAlignment(.center)
                    .padding(.top, UIConstants.Padding.default)

                VStack(spacing: UIConstants.Input.externalPadding) {
                    // Account selector
                    SharedInputView(header: L10n.Contacts.Add.useAccountLabel) {
                        UniversalInputCollection.DropDownMenu(
                            prompt: L10n.Contacts.Add.useAccountPrompt,
                            elements: viewModel.activeAccounts,
                            selected: $viewModel.ownerCredentials,
                            focus: $focus,
                            fieldType: .account
                        )
                    }

                    // Contact text input
                    SharedInputView(header: L10n.Contacts.Add.newContactLabel) {
                        UniversalInputCollection.TextField(
                            prompt: L10n.Contacts.Add.newContactPrompt,
                            text: $viewModel.contactJID,
                            focus: $focus,
                            fieldType: .contact,
                            contentType: .emailAddress,
                            keyboardType: .emailAddress,
                            submitLabel: .done,
                            action: {
                                focus = .account
                            }
                        )
                    }
                }

                // Save button
                Button {
                    focus = nil
                    viewModel.save()
                } label: {
                    Text(L10n.Global.save)
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!viewModel.inputValid)
                .padding(.top)

                //
                Spacer()
            }
            .skeleton { viewModel.addPhase == .inProgress }
            .padding(.horizontal, UIConstants.Padding.default)
        }
        .task {
            await viewModel.start()
        }
        .background(
            Color.Material.Background.light
                .ignoresSafeArea()
        )
        .sharedTopBar(
            title: L10n.Contacts.Add.title,
            subtitle: nil,
            background: .color(.clear),
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "xmark"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .onChange(of: viewModel.addPhase) { _, new in
            switch new {
            case .failed(let err):
                router.showAlert(
                    .alert,
                    title: L10n.Global.error,
                    subtitle: err
                ) {
                    Button(L10n.Global.ok, role: .cancel) {
                        viewModel.resetPhase()
                    }
                }

            case .done:
                viewModel.resetPhase()
                router.dismissScreen()

            case .openSelfChat(let owner):
                viewModel.resetPhase()
                router.dismissScreen()
                Task { @MainActor in
                    await Task.yield()
                    onOpenSelfChat(owner)
                }

            default:
                break
            }
        }
        .onDisappear {
            viewModel.stop()
        }
    }
}
