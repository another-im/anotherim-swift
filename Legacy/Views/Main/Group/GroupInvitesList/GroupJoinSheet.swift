import SwiftUI
import core_types

struct GroupJoinSheet: View {
    private enum Field {
        case userNickname
    }
    
    private enum JoinPhase: Equatable {
        case idle
        case submitting
        case awaitingResult
        case failed(lastError: String)
        case succeeded
        
        var hasStarted: Bool {
            self != .idle
        }
        
        var isSubmitting: Bool {
            if case .submitting = self {
                return true
            } else {
                return false
            }
        }
    }
    
    @Environment(\.router) var router
    
    @FocusState private var focus: Field?
    
    @State private var userNickname: String = ""
    @State private var canShowEmptyFieldError: Bool = false
    
    @State private var phase: JoinPhase = .idle
    
    let invite: MUCInvitation
    let onJoinSucceeded: ((String) -> Void)?

    init(invite: MUCInvitation, onJoinSucceeded: ((String) -> Void)? = nil) {
        self.invite = invite
        self.onJoinSucceeded = onJoinSucceeded
    }
    
    private var inviteKey: MUCIncomingInvitesState.Key {
        MUCIncomingInvitesState.Key(invitation: invite)
    }

    private var nicknameValidationError: MUCTextInputValidationError? {
        guard !userNickname.isEmpty else {
            return canShowEmptyFieldError ? MUCTextInputValidationError.required : nil
        }
        return MUCTextInputValidator.validateNickname(userNickname)
    }

    private var nicknameError: String? {
        guard let error = nicknameValidationError else {
            return nil
        }
        return MUCTextInputValidator.message(for: error, field: .nickname)
    }

    private var canJoinGroup: Bool {
        return !userNickname.isEmpty && nicknameValidationError == nil && !phase.isSubmitting
    }
    
    var body: some View {
        VStack(spacing: 24) {
            // Group Info
            VStack(spacing: UIConstants.defaultSpacing) {
                SharedAvatarView(
                    iconType: .charCircle("G"),
                    iconSize: .large
                )

                VStack(spacing: UIConstants.mediumSpacing) {
                    Text("Group Name")
                        .font(.head2semibold)
                        .foregroundStyle(Color.Material.Text.main)
                        .multilineTextAlignment(.center)

                    Text(L10n.Group.Invite.Join.members(10))
                        .font(.body3)
                        .foregroundStyle(Color.Material.Text.sub)
                }
            }

            // Nickname
            SharedInputView(
                header: L10n.Group.Invite.Nickname.title,
                info: L10n.Group.Invite.Nickname.info
            ) {
                UniversalInputCollection.TextField(
                    prompt: L10n.Group.Invite.Nickname.placeholder,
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
            .disabled(phase.isSubmitting)

            // Join Button
            Button {
                guard !phase.isSubmitting else { return }
                canShowEmptyFieldError = true
                guard canJoinGroup else { return }
                
                phase = .submitting
                focus = nil
                
                Task {
                    await appStore.send(.muc(.acceptInvite(invitation: invite, nick: userNickname)))
                }
            } label: {
                HStack(spacing: UIConstants.smallSpacing) {
                    if phase.isSubmitting {
                        ProgressView()
                            .tint(Color.Material.Text.primaryButton)
                    }
                    
                    Text(L10n.Group.Invite.Join.button)
                }
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(phase.isSubmitting)
        }
        .padding(UIConstants.defaultPadding)
        .background(Color.Material.Background.dark)
        .navigationBarBackButtonHidden()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button {
                    router.dismissScreen()
                } label: {
                    Image(systemName: "xmark")
                        .font(.title2semibold)
                        .foregroundStyle(Color.Material.Elements.active)
                }
                .disabled(phase.isSubmitting)
            }
        }
        .toolbarBackground(.hidden, for: .navigationBar)
        .task {
            for await state in await appStore.stateStream() {
                let status = state.mucIncomingInvites.statusByKey[inviteKey]
                let inviteStillExists = state.receivedMucInvites.contains { currentInvite in
                    MUCIncomingInvitesState.Key(invitation: currentInvite) == inviteKey
                }
                
                handleIncomingInviteState(status: status, inviteStillExists: inviteStillExists)
            }
        }
    }
    
    private func handleIncomingInviteState(
        status: MUCIncomingInvitesState.Status?,
        inviteStillExists: Bool
    ) {
        switch status {
        case .accepting:
            guard phase.hasStarted else { return }
            phase = .submitting
            
        case .failed(let reason):
            guard phase.hasStarted else { return }
            
            if case .failed(let lastError) = phase, lastError == reason {
                return
            }
            
            phase = .failed(lastError: reason)
            showErrorAlert(description: reason)
            
        case .idle:
            guard phase.hasStarted else { return }
            
            if phase.isSubmitting {
                phase = .awaitingResult
            }
            
        case nil:
            guard phase.hasStarted else { return }
            
            if !inviteStillExists {
                guard phase != .succeeded else { return }
                phase = .succeeded
                router.dismissScreen()
                onJoinSucceeded?(invite.roomJid)
                return
            }
            
            if phase.isSubmitting {
                phase = .awaitingResult
            }
        }
    }
    
    private func showErrorAlert(description: String) {
        router.showAlert(
            .alert,
            title: L10n.Global.Error.title,
            subtitle: description
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        }
    }
}
