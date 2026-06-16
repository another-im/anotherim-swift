import SwiftUI
import another_xmpp_swift

struct GroupCreatingScreen: View {
    enum Field {
        case groupName
        case userNickname
    }
    
    @Environment(\.router) var router

    @FocusState private var focus: Field?
    
    @State private var ownerJid: String?

    @State private var groupName: String = ""
    @State private var userNickname: String = ""
    
    @State private var createGroupState: CreateMUCState.State = .idle
    @State private var roomJidFromFlow: String?
    
    @State private var hasSubmittedCreate: Bool = false
    @State private var didEmitConfiguredCallback: Bool = false
    
    @State private var canShowEmptyFieldError: Bool = false

    @State private var chosenContacts: Set<RosterItem> = []
    
    let onRoomConfigured: ((String) -> Void)?
    
    private var isLoading: Bool {
        return createGroupState == .creatingRoom ||
        createGroupState == .configuringRoom ||
        createGroupState == .sendingInvites
    }

    private var roomIdValidationError: MUCTextInputValidationError? {
        guard !groupName.isEmpty else {
            return canShowEmptyFieldError ? MUCTextInputValidationError.required : nil
        }
        return MUCTextInputValidator.validateRoomId(groupName)
    }

    private var nicknameValidationError: MUCTextInputValidationError? {
        guard !userNickname.isEmpty else {
            return canShowEmptyFieldError ? MUCTextInputValidationError.required : nil
        }
        return MUCTextInputValidator.validateNickname(userNickname)
    }

    private var roomIdError: String? {
        guard let error = roomIdValidationError else { return nil }
        return MUCTextInputValidator.message(for: error, field: .roomId)
    }

    private var nicknameError: String? {
        guard let error = nicknameValidationError else { return nil }
        return MUCTextInputValidator.message(for: error, field: .nickname)
    }

    private var canCreateGroup: Bool {
        ownerJid != nil &&
        roomIdValidationError == nil &&
        nicknameValidationError == nil &&
        !isLoading
    }
    
    init(onRoomConfigured: ((String) -> Void)? = nil) {
        self.onRoomConfigured = onRoomConfigured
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
                    submitLabel: .done,
                    error: .constant(roomIdError)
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
                    submitLabel: .done,
                    error: .constant(nicknameError)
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
                    guard let ownerJid else { return }
                    canShowEmptyFieldError = true
                    guard canCreateGroup else { return }

                    hasSubmittedCreate = true
                    didEmitConfiguredCallback = false
                    roomJidFromFlow = nil
                    focus = nil
                    
                    Task {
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
                .disabled(!canCreateGroup)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                ownerJid = state.accounts.list.filter { $0.isSelected }.first?.bareJidStr
                roomJidFromFlow = state.createMUC.roomConfig?.roomJid
                createGroupState = state.createMUC.loadingState
            }
        }
        .onChange(of: createGroupState) { old, new in
            guard hasSubmittedCreate else { return }
            
            if case .failed(let description) = new {
                showErrorAlert(description: description)
                hasSubmittedCreate = false
                didEmitConfiguredCallback = false
                return
            }
            
            let reachedConfiguredRoomState = old == .configuringRoom &&
                (new == .sendingInvites || new == .done)
            let reachedExistingRoomFallbackState = old == .creatingRoom && new == .done
            guard reachedConfiguredRoomState || reachedExistingRoomFallbackState,
                !didEmitConfiguredCallback else {
                return
            }
            
            guard let roomJid = roomJidFromFlow else {
                showErrorAlert(description: "Failed to determine room JID after configuration")
                hasSubmittedCreate = false
                return
            }
            
            didEmitConfiguredCallback = true
            hasSubmittedCreate = false
            onRoomConfigured?(roomJid)
            router.dismissScreen()
        }
    }
    
    // TODO: Localize description
    private func showErrorAlert(description: String) {
        router.showAlert(
            .alert,
            title: L10n.Global.Error.title,
            subtitle: "\(description)"
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        }
    }
}
