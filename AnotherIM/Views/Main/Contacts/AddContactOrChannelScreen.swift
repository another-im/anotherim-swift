import SwiftUI

struct AddContactOrChannelScreen: View {
    @Environment(\.router) var router

    enum Field {
        case account
        case contact
    }

    @FocusState private var focus: Field?

    @State private var ownerCredentials: Account?
    @State private var contactJID: String = ""
    @State private var activeAccounts: [Account] = []
    @State private var changingStep: RosterState.ChangingStep = .done

    var body: some View {
        ZStack {
            // Background color
            Color.Material.Background.light
                .ignoresSafeArea()

            // Content
            VStack(spacing: 0) {
                // Header
                SharedNavigationBar(
                    leftButton: .init(
                        image: Image(systemName: "xmark"),
                        action: {
                            router.dismissScreen()
                        }
                    ),
                    centerText: .init(text: L10n.Contacts.Add.title),
                    rightButton: .init(
                        image: Image(systemName: "plus.viewfinder"),
                        action: {
                            print("Scan QR-code")
                        }
                    )
                )

                // Content
                VStack(spacing: 16) {
                    // Explanation text
                    Text(L10n.Contacts.Add.explanation)
                        .font(.body3)
                        .foregroundColor(.Material.Shape.separator)
                        .multilineTextAlignment(.center)
                        .padding(.top, 16)

                    // Account selector
                    HStack(spacing: 0) {
                        Text("Use account:")
                            .font(.body2)
                            .foregroundColor(.Material.Text.main)
                            .frame(alignment: .leading)
                        Spacer()
                    }
                    UniversalInputCollection.DropDownMenu(
                        prompt: "Use account",
                        elements: activeAccounts,
                        selected: $ownerCredentials,
                        focus: $focus,
                        fieldType: .account
                    )

                    // Contact text input
                    HStack(spacing: 0) {
                        Text("Contact JID:")
                            .font(.body2)
                            .foregroundColor(.Material.Text.main)
                            .frame(alignment: .leading)
                        Spacer()
                    }
                    UniversalInputCollection.TextField(
                        prompt: "Contact or channel JID",
                        text: $contactJID,
                        focus: $focus,
                        fieldType: .contact,
                        contentType: .emailAddress,
                        keyboardType: .emailAddress,
                        submitLabel: .done,
                        action: {
                            focus = .account
                        }
                    )

                    // Save button
                    Button {
                        focus = nil
                        save()
                    } label: {
                        Text(L10n.Global.save)
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(!inputValid)
                    .padding(.top)
                    Spacer()
                }
                .skeleton { changingStep == .inProgress }
                .padding(.horizontal, 32)
            }
        }
        .onChange(of: changingStep) { old, new in
            if new == .failure {
                router.showAlert(
                    .alert,
                    title: L10n.Global.Error.title,
                    subtitle: L10n.Contacts.Performing.error
                ) {
                    Button(L10n.Global.ok, role: .cancel) {
                        Task {
                            await appStore.send(.roster(.resetStep))
                        }
                    }
                }
            } else if old == .inProgress, new == .done {
                router.dismissScreen()
                Task {
                    await appStore.send(.roster(.resetStep))
                }
            }
        }
        .task {
            for await state in await appStore.stateStream() {
                changingStep = state.roster.changeStep
                activeAccounts = state.accounts.list.filter { $0.isActive }
                if ownerCredentials == nil, let firstAccount = activeAccounts.first {
                    ownerCredentials = firstAccount
                }
            }
        }
    }

    private var inputValid: Bool {
        ownerCredentials != nil && !contactJID.isEmpty && UniversalInputCollection.Validators.isEmail(contactJID)
    }

    private func save() {
        guard let ownerCredentials = ownerCredentials else { return }
        Task.detached {
            await appStore.send(.roster(.addContact(owner: ownerCredentials.bareJidStr, jid: contactJID)))
        }
    }
}
