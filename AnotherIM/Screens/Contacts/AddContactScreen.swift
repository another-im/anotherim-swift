import SwiftfulRouting
import SwiftUI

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

    init(
        viewModel: AddContactViewModel,
        onOpenSelfChat: @escaping @MainActor (BareJID) -> Void
    ) {
        _viewModel = StateObject(wrappedValue: viewModel)
        self.onOpenSelfChat = onOpenSelfChat
    }

    var body: some View {
        NavigationStack {
            Form {
                // One account needs no choice, as in New group and Join a group.
                if viewModel.activeAccounts.count > 1 {
                    Picker(String(localized: "Rooms.account", defaultValue: "Account"), selection: owner) {
                        ForEach(viewModel.activeAccounts, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
                SharedSection {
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
                        Button(String(
                            localized: "Contacts.Add.suggestedName",
                            defaultValue: "Use the name the link gives: \(viewModel.suggestedName)"
                        )) {
                            viewModel.contactName = viewModel.suggestedName
                        }
                    } else {
                        Text(String(localized: "Contacts.Add.note", defaultValue: "They are asked to share their status with you"))
                    }
                }
                if !viewModel.candidates.isEmpty || viewModel.isTranslating {
                    candidatesSection
                } else if let telegram = viewModel.unlinkedTelegram {
                    SharedSection(
                        header: EmptyView(),
                        footer: Text(String(
                            localized: "Contacts.Add.linkTelegram.note",
                            defaultValue: "Link Telegram to add people by their @username"
                        ))
                    ) {
                        Button(String(localized: "Networks.link.title", defaultValue: "Link \(telegram.title)") + "…") {
                            let api = try? env.api()
                            router.showScreen(.sheet) { _ in
                                GatewayLinkSheet(entry: telegram, api: api)
                                    .onDisappear { viewModel.translate() }
                            }
                        }
                    }
                }
            }
            .disabled(viewModel.addPhase == .inProgress)
            .navigationTitle(String(localized: .contactsAddTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: .globalCancel)) { router.dismissScreen() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.addPhase == .inProgress {
                        ProgressView()
                    } else {
                        Button(String(localized: "Contacts.Add.add", defaultValue: "Add"), action: save)
                            .disabled(!viewModel.inputValid)
                    }
                }
            }
        }
        .task {
            await viewModel.start()
            if viewModel.contactJID.isEmpty { focus = .contact }
        }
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

            case .isRoom(let room):
                router.showAlert(
                    .alert,
                    title: String(localized: "Contacts.Add.check.room", defaultValue: "\(room.rawValue) is a room"),
                    subtitle: String(localized: "Contacts.Add.check.roomJoin", defaultValue: "Rooms are joined, not added as contacts.")
                ) {
                    Button(String(localized: "Contacts.Add.check.joinRoom", defaultValue: "Join room")) {
                        viewModel.resetPhase()
                        router.dismissScreen()
                        // the room's link: Join a group comes up with it, as for a link tapped. it goes once
                        // this sheet is down, or the sheet it asks for is not shown at all
                        guard let url = URL(string: "xmpp:\(room.rawValue)?join") else { return }
                        Task { @MainActor [links = env.links] in
                            try? await Task.sleep(for: .milliseconds(600))
                            links.receive(url)
                        }
                    }
                    Button(String(localized: .globalCancel), role: .cancel) {
                        viewModel.resetPhase()
                    }
                }

            case .unanswered(let why):
                router.showAlert(.alert, title: why, subtitle: nil) {
                    Button(String(localized: "Contacts.Add.check.addAnyway", defaultValue: "Add anyway")) {
                        viewModel.resetPhase()
                        viewModel.save(anyway: true)
                    }
                    Button(String(localized: .globalCancel), role: .cancel) {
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
        .onChange(of: viewModel.contactJID) {
            viewModel.translate()
        }
        .onChange(of: viewModel.ownerCredentials) {
            viewModel.translate()
            Task { await viewModel.readGateways() }
        }
    }

    private var addressPrompt: String {
        viewModel.reachesOtherNetworks
            ? String(localized: "Contacts.Add.addressOrNetwork", defaultValue: "Address, @username or phone number")
            : String(localized: "Contacts.Add.address", defaultValue: "name@example.org")
    }

    /// Whom the account's gateways found for the text, one to pick.
    private var candidatesSection: some View {
        SharedSection(String(localized: "Contacts.Add.found", defaultValue: "On other networks")) {
            ForEach(viewModel.candidates) { candidate in
                Button {
                    viewModel.chosenCandidate = candidate
                } label: {
                    HStack(spacing: SharedStyle.Space.x12) {
                        GatewayMark(network: candidate.gateway.network, side: SharedStyle.Fonts.element(28))
                        VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                            Text(candidate.gateway.title)
                                .foregroundStyle(SharedStyle.Colors.Text.main)
                            Text(candidate.jid.rawValue)
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        if viewModel.chosenCandidate == candidate {
                            Image(systemName: "checkmark")
                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(viewModel.chosenCandidate == candidate ? .isSelected : [])
            }
            if viewModel.isTranslating {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// The picker's choice; the first account until the model has one.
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
}
