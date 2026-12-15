import SwiftfulRouting
import SwiftUI

/// Add a contact: the account when there are several, the address (or what they go by on another network the
/// account reaches) and a name, whom the gateways found for it, and Link Telegram… where an @username has no
/// gateway linked. Add checks the address first: a room is offered to join, one that cannot be a contact says
/// why, a server that does not answer asks whether to add anyway.
struct AddContactScreen: View {
    @Environment(\.router) private var router
    @EnvironmentObject private var env: AppEnvironment
    @StateObject private var viewModel: AddContactViewModel
    private let onOpenSelfChat: @MainActor (BareJID) -> Void

    enum Field {
        case contact
        case name
    }

    @FocusState private var focus: Field?
    @State private var linking: GatewayEntry?

    init(viewModel: AddContactViewModel, onOpenSelfChat: @escaping @MainActor (BareJID) -> Void) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onOpenSelfChat = onOpenSelfChat
    }

    var body: some View {
        KitFormSheet(
            title: String(localized: .contactsAddTitle),
            confirmTitle: String(localized: "Contacts.Add.add", defaultValue: "Add"),
            canConfirm: viewModel.inputValid,
            isWorking: viewModel.addPhase == .inProgress,
            onCancel: { router.dismissScreen() },
            onConfirm: save,
            content: {
                Group {
                    if viewModel.activeAccounts.count > 1 {
                        Picker(String(localized: "Rooms.account", defaultValue: "Account"), selection: owner) {
                            ForEach(viewModel.activeAccounts, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                    fieldsSection
                    if !viewModel.candidates.isEmpty || viewModel.isTranslating {
                        candidatesSection
                    } else if let telegram = viewModel.unlinkedTelegram {
                        linkSection(telegram)
                    }
                }
                .disabled(viewModel.addPhase == .inProgress)
            }
        )
        .sharedSheet(item: $linking, onDismiss: viewModel.translate) { entry in
            GatewayLinkSheet(entry: entry, api: try? env.api())
        }
        .task {
            await viewModel.start()
            if viewModel.contactJID.isEmpty { focus = .contact }
        }
        .onChange(of: viewModel.addPhase) { _, phase in react(to: phase) }
        .onDisappear { viewModel.stop() }
        .onChange(of: viewModel.contactJID) { viewModel.translate() }
        .onChange(of: viewModel.ownerCredentials) {
            viewModel.translate()
            Task { await viewModel.readGateways() }
        }
    }

    private var fieldsSection: some View {
        Section {
            TextField(addressPrompt, text: $viewModel.contactJID)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .contact)
                .onSubmit { focus = .name }
            TextField(String(localized: "Contacts.Add.name", defaultValue: "Name (optional)"), text: $viewModel.contactName)
                .textContentType(.name)
                .submitLabel(.done)
                .focused($focus, equals: .name)
                .onSubmit(save)
        } footer: {
            if !viewModel.suggestedName.isEmpty, viewModel.contactName.isEmpty {
                let name = viewModel.suggestedName
                Button(String(localized: "Contacts.Add.suggestedName", defaultValue: "Use the name the link gives: \(name)")) {
                    viewModel.contactName = viewModel.suggestedName
                }
                .font(SharedStyle.Fonts.sectionNote)
            } else {
                Text(String(localized: "Contacts.Add.note", defaultValue: "They are asked to share their status with you"))
                    .font(SharedStyle.Fonts.sectionNote)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
    }

    private var addressPrompt: String {
        viewModel.reachesOtherNetworks
            ? String(localized: "Contacts.Add.addressOrNetwork", defaultValue: "Address, @username or phone number")
            : String(localized: "Contacts.Add.address", defaultValue: "name@example.org")
    }

    /// whom the account's gateways found for the text, one to pick
    private var candidatesSection: some View {
        KitSection(title: String(localized: "Contacts.Add.found", defaultValue: "On other networks")) {
            ForEach(viewModel.candidates) { candidate in
                let isChosen = viewModel.chosenCandidate == candidate
                Button {
                    viewModel.chosenCandidate = candidate
                } label: {
                    KitRow(
                        title: candidate.gateway.title,
                        subtitle: candidate.jid.rawValue,
                        leading: { GatewayMark(network: candidate.gateway.network, side: SharedStyle.Fonts.element(28)) },
                        trailing: {
                            if isChosen {
                                Image(systemName: "checkmark")
                                    .font(SharedStyle.Fonts.body.weight(.semibold))
                                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                            }
                        }
                    )
                }
                .buttonStyle(KitRowButtonStyle())
                .accessibilityAddTraits(isChosen ? .isSelected : [])
            }
            if viewModel.isTranslating {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func linkSection(_ telegram: GatewayEntry) -> some View {
        let name = telegram.title
        return KitSection(note: String(localized: "Contacts.Add.linkTelegram.note", defaultValue: "Link Telegram to add people by their @username")) {
            Button {
                linking = telegram
            } label: {
                KitRow(String(localized: "Contacts.Add.link", defaultValue: "Link \(name)…"), titleColor: SharedStyle.Colors.Elements.active)
            }
            .buttonStyle(KitRowButtonStyle())
        }
    }

    /// the picker's choice; the first account until the model has one
    private var owner: Binding<BareJID> {
        Binding(
            get: { viewModel.ownerCredentials ?? viewModel.activeAccounts[0] },
            set: { viewModel.ownerCredentials = $0 }
        )
    }

    private func save() {
        guard viewModel.inputValid else { return }
        focus = nil
        viewModel.save()
    }

    private func react(to phase: AddContactPhase) {
        switch phase {
        case .failed(let why):
            router.showAlert(.alert, title: String(localized: .globalError), subtitle: why) {
                Button(String(localized: .globalOk), role: .cancel) { viewModel.resetPhase() }
            }

        case .isRoom(let room):
            let address = room.rawValue
            router.showAlert(
                .alert,
                title: String(localized: "Contacts.Add.check.room", defaultValue: "\(address) is a room"),
                subtitle: String(localized: "Contacts.Add.check.roomJoin", defaultValue: "Rooms are joined, not added as contacts.")
            ) {
                Button(String(localized: "Contacts.Add.check.joinRoom", defaultValue: "Join room")) { join(room) }
                Button(String(localized: .globalCancel), role: .cancel) { viewModel.resetPhase() }
            }

        case .unanswered(let why):
            router.showAlert(.alert, title: why, subtitle: nil) {
                Button(String(localized: "Contacts.Add.check.addAnyway", defaultValue: "Add anyway")) {
                    viewModel.resetPhase()
                    viewModel.save(anyway: true)
                }
                Button(String(localized: .globalCancel), role: .cancel) { viewModel.resetPhase() }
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

        case .idle, .inProgress:
            break
        }
    }

    /// the room's link: join a group comes up with it once this sheet is down, as for a link tapped
    private func join(_ room: BareJID) {
        viewModel.resetPhase()
        router.dismissScreen()
        guard let url = URL(string: "xmpp:\(room.rawValue)?join") else { return }
        Task { @MainActor [links = env.links] in
            try? await Task.sleep(for: .milliseconds(600))
            links.receive(url)
        }
    }
}
