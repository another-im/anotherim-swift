import SwiftfulRouting
import SwiftUI

/// Add Contact as a form sheet (plan item 34): the account it goes to, the address, a name of our own (the link's
/// offered with a tap); Cancel and Save in the bar, Save off until the address is one. Our own address opens the
/// notes chat instead.
struct AddContactScreen: View {
    @Environment(\.router) private var router
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: AddContactViewModel
    private let onOpenSelfChat: @MainActor (BareJID) -> Void

    enum Field {
        case contact
        case name
    }

    @FocusState private var focus: Field?

    init(viewModel: AddContactViewModel, onOpenSelfChat: @escaping @MainActor (BareJID) -> Void) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onOpenSelfChat = onOpenSelfChat
    }

    var body: some View {
        KitFormSheet(
            title: String(localized: .contactsAddTitle),
            confirmTitle: String(localized: .globalSave),
            canConfirm: viewModel.inputValid,
            isWorking: viewModel.addPhase == .inProgress,
            onCancel: close,
            onConfirm: save,
            content: { form }
        )
        .task { await viewModel.start() }
        .onChange(of: viewModel.addPhase) { _, new in
            switch new {
            case .failed(let error):
                router.showAlert(.alert, title: String(localized: .globalError), subtitle: error) {
                    Button(String(localized: .globalOk), role: .cancel) { viewModel.resetPhase() }
                }

            case .done:
                viewModel.resetPhase()
                close()

            case .openSelfChat(let owner):
                viewModel.resetPhase()
                close()
                Task { @MainActor in
                    await Task.yield()
                    onOpenSelfChat(owner)
                }

            default:
                break
            }
        }
        .onDisappear { viewModel.stop() }
    }

    @ViewBuilder
    private var form: some View {
        if viewModel.activeAccounts.count > 1 {
            KitSection(title: String(localized: .contactsAddUseAccountLabel)) {
                Picker(String(localized: .contactsAddUseAccountPrompt), selection: $viewModel.ownerCredentials) {
                    ForEach(viewModel.activeAccounts, id: \.self) { account in
                        Text(account.rawValue).tag(Optional(account))
                    }
                }
                .font(SharedStyle.Fonts.body)
            }
        }
        KitSection(title: String(localized: .contactsAddNewContactLabel), note: String(localized: .contactsAddExplanation)) {
            TextField(String(localized: .contactsAddNewContactPrompt), text: $viewModel.contactJID)
                .font(SharedStyle.Fonts.body)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .contact)
                .onSubmit { focus = .name }
        }
        KitSection(title: String(localized: "Contacts.Add.nameLabel", defaultValue: "Name (optional)")) {
            TextField(String(localized: "Contacts.Add.namePrompt", defaultValue: "How you want to see them"), text: $viewModel.contactName)
                .font(SharedStyle.Fonts.body)
                .textContentType(.name)
                .submitLabel(.done)
                .focused($focus, equals: .name)
                .onSubmit {
                    if viewModel.inputValid { save() }
                }
            if !viewModel.suggestedName.isEmpty, viewModel.contactName.isEmpty {
                KitActionRow(title: String(
                    localized: "Contacts.Add.suggestedName",
                    defaultValue: "Use the name the link gives: \(viewModel.suggestedName)"
                )) {
                    viewModel.contactName = viewModel.suggestedName
                }
            }
        }
        .onAppear {
            if viewModel.contactJID.isEmpty { focus = .contact }
        }
    }

    private func save() {
        focus = nil
        viewModel.save()
    }

    /// the sheet's own dismissal, a full-screen cover's too
    private func close() {
        dismiss()
    }
}
