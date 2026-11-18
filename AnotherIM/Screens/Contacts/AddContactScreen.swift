import SwiftfulRouting
import SwiftUI

struct AddContactScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: AddContactViewModel
    private let onOpenSelfChat: @MainActor (BareJID) -> Void

    enum Field {
        case account
        case contact
        case name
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
            VStack(spacing: SharedStyle.Space.x32) {
                // Explanation text
                Text(String(localized: .contactsAddExplanation))
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .multilineTextAlignment(.center)
                    .padding(.top, SharedStyle.Space.x16)

                VStack(spacing: SharedStyle.Input.externalPadding) {
                    // Account selector
                    SharedInputView(header: String(localized: .contactsAddUseAccountLabel)) {
                        UniversalInputCollection.DropDownMenu(
                            prompt: String(localized: .contactsAddUseAccountPrompt),
                            elements: viewModel.activeAccounts,
                            selected: $viewModel.ownerCredentials,
                            focus: $focus,
                            fieldType: .account
                        )
                    }

                    // Contact text input
                    SharedInputView(header: String(localized: .contactsAddNewContactLabel)) {
                        UniversalInputCollection.TextField(
                            prompt: String(localized: .contactsAddNewContactPrompt),
                            text: $viewModel.contactJID,
                            focus: $focus,
                            fieldType: .contact,
                            contentType: .emailAddress,
                            keyboardType: .emailAddress,
                            submitLabel: .next,
                            action: {
                                focus = .name
                            }
                        )
                    }

                    // Optional name
                    SharedInputView(header: String(localized: "Contacts.Add.nameLabel", defaultValue: "Name (optional)")) {
                        UniversalInputCollection.TextField(
                            prompt: String(localized: "Contacts.Add.namePrompt", defaultValue: "How you want to see them"),
                            text: $viewModel.contactName,
                            focus: $focus,
                            fieldType: .name,
                            contentType: .name,
                            keyboardType: .default,
                            submitLabel: .done,
                            action: {
                                focus = nil
                                if viewModel.inputValid {
                                    viewModel.save()
                                }
                            }
                        )
                    }

                    if !viewModel.suggestedName.isEmpty, viewModel.contactName.isEmpty {
                        Button {
                            viewModel.contactName = viewModel.suggestedName
                        } label: {
                            Text(String(
                                localized: "Contacts.Add.suggestedName",
                                defaultValue: "Use the name the link gives: \(viewModel.suggestedName)"
                            ))
                            .font(SharedStyle.Fonts.caption)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }

                // Save button
                Button {
                    focus = nil
                    viewModel.save()
                } label: {
                    Text(String(localized: .globalSave))
                }
                .buttonStyle(PrimaryButtonStyle())
                .disabled(!viewModel.inputValid)
                .padding(.top)

                //
                Spacer()
            }
            .skeleton { viewModel.addPhase == .inProgress }
            .padding(.horizontal, SharedStyle.Space.x16)
        }
        .task {
            await viewModel.start()
        }
        .background(
            SharedStyle.Colors.Background.light
                .ignoresSafeArea()
        )
        .sharedTopBar(
            title: String(localized: .contactsAddTitle),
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
        .sharedTopBarOverWindow()
        .onChange(of: viewModel.addPhase) { _, new in
            switch new {
            case .failed(let err):
                router.showAlert(
                    .alert,
                    title: String(localized: .globalError),
                    subtitle: err
                ) {
                    Button(String(localized: .globalOk), role: .cancel) {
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
