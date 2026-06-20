import another_xmpp
import SwiftUI

struct AddContactScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: AddContactViewModel

    init(viewModel: AddContactViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        Text("Help me")
    }
}

// import SwiftUI
//
// struct AddContactOrChannelScreen: View {
//     @Environment(\.router) var router
//
//     enum Field {
//         case account
//         case contact
//     }
//
//     @FocusState private var focus: Field?
//
//     @State private var ownerCredentials: Account?
//     @State private var contactJID: String = ""
//     @State private var activeAccounts: [Account] = []
//     @State private var changingStep: RosterState.ChangingStep = .done
//
//     private var inputValid: Bool {
//         ownerCredentials != nil && !contactJID.isEmpty && UniversalInputCollection.Validators.isEmail(contactJID)
//     }
//
//     var body: some View {
//         VStack(spacing: 0) {
//             // Content
//             VStack(spacing: 32) {
//                 // Explanation text
//                 Text(L10n.Contacts.Add.explanation)
//                     .font(.body3)
//                     .foregroundStyle(Color.Material.Text.sub)
//                     .multilineTextAlignment(.center)
//                     .padding(.top, UIConstants.defaultPadding)
//
//                 VStack(spacing: UIConstants.inputExternalPadding) {
//                     // Account selector
//                     SharedInputView(header: L10n.Contacts.Add.useAccountLabel) {
//                         UniversalInputCollection.DropDownMenu(
//                             prompt: L10n.Contacts.Add.useAccountPrompt,
//                             elements: activeAccounts,
//                             selected: $ownerCredentials,
//                             focus: $focus,
//                             fieldType: .account
//                         )
//                     }
//
//                     // Contact text input
//                     SharedInputView(header: L10n.Contacts.Add.newContactLabel) {
//                         UniversalInputCollection.TextField(
//                             prompt: L10n.Contacts.Add.newContactPrompt,
//                             text: $contactJID,
//                             focus: $focus,
//                             fieldType: .contact,
//                             contentType: .emailAddress,
//                             keyboardType: .emailAddress,
//                             submitLabel: .done,
//                             action: {
//                                 focus = .account
//                             }
//                         )
//                     }
//                 }
//
//                 // Save button
//                 Button {
//                     focus = nil
//                     save()
//                 } label: {
//                     Text(L10n.Global.save)
//                 }
//                 .buttonStyle(PrimaryButtonStyle())
//                 .disabled(!inputValid)
//                 .padding(.top)
//                 Spacer()
//             }
//             .skeleton { changingStep == .inProgress }
//             .padding(.horizontal, UIConstants.defaultPadding)
//         }
//         .background(
//             Color.Material.Background.light
//                 .ignoresSafeArea()
//         )
//         .navigationTitle(L10n.Contacts.Add.title)
//         .navigationBarTitleDisplayMode(.inline)
//         .toolbar {
//             SharedNavBarButton(
//                 placement: .navigation,
//                 image: Image(systemName: "xmark"),
//             ) {
//                 router.dismissScreen()
//             }
//
//             SharedNavBarButton(
//                 placement: .topBarTrailing,
//                 image: Image(systemName: "plus.viewfinder"),
//             ) {
//                 print("Scan QR Code not implemented")
//             }
//         }
//         .toolbarBackground(Material.ultraThin, for: .navigationBar)
//         .toolbarBackground(.visible, for: .navigationBar)
//         .onChange(of: changingStep) { old, new in
//             if new == .failure {
//                 router.showAlert(
//                     .alert,
//                     title: L10n.Global.Error.title,
//                     subtitle: L10n.Contacts.Performing.error
//                 ) {
//                     Button(L10n.Global.ok, role: .cancel) {
//                         Task {
//                             await appStore.send(.roster(.resetStep))
//                         }
//                     }
//                 }
//             } else if old == .inProgress, new == .done {
//                 router.dismissScreen()
//                 Task {
//                     await appStore.send(.roster(.resetStep))
//                 }
//             }
//         }
//         .task {
//             for await state in await appStore.stateStream() {
//                 changingStep = state.roster.changeStep
//                 activeAccounts = state.accounts.list.filter { $0.isActive }
//                 if ownerCredentials == nil, let firstAccount = activeAccounts.first {
//                     ownerCredentials = firstAccount
//                 }
//             }
//         }
//     }
//
//     private func save() {
//         guard let ownerCredentials = ownerCredentials else { return }
//         Task.detached {
//             await appStore.send(.roster(.addContact(owner: ownerCredentials.bareJidStr, jid: contactJID)))
//         }
//     }
// }
