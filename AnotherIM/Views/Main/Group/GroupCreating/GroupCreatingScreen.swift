import SwiftUI
import another_xmpp_swift

struct GroupCreatingScreen: View {
    @Environment(\.router) var router

    @FocusState private var focus: Field?
    
    @State private var ownerJid: String?

    @State private var groupName: String = ""
    @State private var userNickname: String = ""
    
    @State private var createGroupState: CreateMUCState.State = .idle

    enum Field {
        case groupName
        case userNickname
    }

    @State private var chosenContacts: Set<RosterItem> = []
    
    private var isLoading: Bool {
        return createGroupState == .creatingRoom ||
        createGroupState == .configuringRoom ||
        createGroupState == .sendingInvites
    }

    var body: some View {
        List {
            // Avatar
            Section {
                SetPhotoView(
                    buttonTitle: L10n.Group.Create.Avatar.button
                )
            }
            .listRowBackground(Color.clear)

            // Name
            SharedInputView(
                header: L10n.Group.Create.GroupName.title
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Group.Create.GroupName.placeholder,
                    text: $groupName,
                    focus: $focus,
                    fieldType: .groupName,
                    contentType: .username,
                    keyboardType: .default,
                    submitLabel: .done
                ) {
                    focus = .userNickname
                }
            }

            // Nickname
            SharedInputView(
                header: L10n.Group.Create.Nickname.title,
                info: L10n.Group.Create.Nickname.info
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Group.Create.Nickname.placeholder,
                    text: $userNickname,
                    focus: $focus,
                    fieldType: .userNickname,
                    contentType: .username,
                    keyboardType: .default,
                    submitLabel: .done
                ) {
                    focus = nil
                }
            }

            // Members
            Section(
                header: Text(L10n.Group.Create.Members.header)
            ) {
                SharedListAttributedRow(
                    iconName: "person.2.badge.plus.fill",
                    title: L10n.Group.Create.Members.invite,
                    actionIconType: .add
                ) {
                    router.showScreen(.sheet) { _ in
                        MemberInviteScreen(
                            chosenContacts: $chosenContacts
                        )
                    }
                }
                .padding(4)

                ForEach(
                    chosenContacts.sorted(by: { $0.jid < $1.jid }),
                    id: \.id
                ) { contact in
                    GroupMemberRow(
                        contact: contact,
                        type: .invite
                    )
                }
                .onDelete { indexSet in
                    indexSet
                        .map { Array(chosenContacts)[$0] }
                        .forEach { chosenContacts.remove($0) }
                }
            }
        }
        .background(Color.Material.Background.dark)
        .skeleton { isLoading }
        .navigationTitle(L10n.Group.Create.header)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(L10n.Global.cancel) {
                    router.dismissScreen()
                }
                .foregroundStyle(Color.Material.Elements.active)
            }
            
            ToolbarItem(placement: .topBarTrailing) {
                Button(L10n.Group.Create.create) {
                    Task {
                        guard let ownerJid else { return }
                        let invitedJids = chosenContacts.map { $0.jid }
                        await appStore.send(
                            .muc(
                                .createRoom(
                                    roomJid: groupName,
                                    ownerJid: ownerJid,
                                    ownerNickname: userNickname,
                                    invitedJids: invitedJids,
                                    inviteReason: nil,
                                    roomPassword: nil
                                )
                            )
                        )
                    }
                }
                .foregroundStyle(Color.Material.Elements.active)
                .disabled(groupName.isEmpty)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                ownerJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                createGroupState = state.createMUC.loadingState
                // TODO: remove print statements
                print("\ncheck: state = \(state.createMUC.loadingState)\n")
            }
        }
        .onChange(of: createGroupState) { _, new in
            if case .failed(let description) = new {
                showErrorAlert(description: description)
            } else if case .done = createGroupState {
                router.dismissScreen()
            }
        }
    }
    
    // TODO: finish with error description
    private func showErrorAlert(description: String) {
        router.showAlert(
            .alert,
            title: L10n.Global.Error.title,
            subtitle: "NOT LOCALIZED: \n\(description)"
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        }
    }
}
