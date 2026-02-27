import another_xmpp_swift
import SwiftUI

struct GroupSettingsScreen: View {
    @Environment(\.router) var router
    @State private var chosenInviteContacts: Set<RosterItem> = []
    @State private var didShowInviteErrorAlert = false
    
    // TODO: add separate UI event for destroying/leaving particular room
    @State private var isWaitingDestroyCompletion = false
    @State private var isWaitingLeaveCompletion = false
    
    let currentUserJid: String
    let roomJid: String

    var body: some View {
        Form {
            Group {
                // Main info
                Section {
                    GroupInfoView(roomJid: roomJid, onLeaveConfirmed: handleLeaveConfirm)
                }
                .listRowBackground(Color.clear)
                .containerRelativeFrame(.horizontal, alignment: .center)

                // Attachments and keys
                Section {
                    SharedListAttributedRow(
                        iconName: "photo.on.rectangle.angled",
                        title: L10n.Group.Settings.Attachments.button,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            AttachmentListScreen()
                        }
                    }

                    SharedListAttributedRow(
                        iconName: "key.shield",
                        title: L10n.Group.Settings.Encryption.button,
                        actionIconType: .app
                    ) {
                        router.showScreen(.push) { _ in
                            EncryptionKeysScreen()
                        }
                    }
                }

                // Owner actions
                Section {
                    SharedListAttributedRow(
                        iconName: "xmark.circle.fill",
                        title: L10n.Group.Settings.Actions.Owner.Destroy.button,
                        role: .destructive
                    ) {
                        router.showAlert(
                            .confirmationDialog,
                            title: L10n.Global.sure,
                            subtitle: L10n.Group.Settings.Actions.Owner.Destroy.confirmation
                        ) {
                            Button(L10n.Global.confirm) {
                                isWaitingDestroyCompletion = true
                                Task {
                                    // TODO: add reason if needed
                                    await appStore.send(.muc(.destroyRoom(roomJid: roomJid, reason: nil)))
                                }
                            }

                            Button(L10n.Global.cancel, role: .cancel) {}
                        }
                    }
                }

                // Members
                Section(
                    header: Text(L10n.Group.Settings.Members.header)
                ) {
                    SharedListAttributedRow(
                        iconName: "person.2.badge.plus.fill",
                        title: L10n.Group.Settings.Members.invite,
                        actionIconType: .add
                    ) {
                        chosenInviteContacts = []
                        router.showScreen(.sheet) { _ in
                            MemberInviteScreen(
                                chosenContacts: $chosenInviteContacts,
                                onConfirmSelection: { selected in
                                    handleInviteConfirm(selected)
                                }
                            )
                        }
                    }
                    .padding(4)

                    // TODO: - GROUPS: list of people in the room
                }
            }
        }
        .background(Color.Material.Background.light)
        .task {
            for await state in await appStore.stateStream() {
                handleInviteFailuresStateUpdate(state)
                handleDestroyStateUpdate(state)
                handleLeaveStateUpdate(state)
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar {
            SharedNavBarButton(
                placement: .navigation,
                image: Image(systemName: "chevron.left")
            ) {
                router.dismissScreen()
            }
        }
        .toolbarBackground(Material.ultraThin, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
    }

    private func handleInviteConfirm(_ selected: Set<RosterItem>) {
        guard !selected.isEmpty else { return }
        let toJids = selected.map(\.jid)
        didShowInviteErrorAlert = false

        Task {
            for toJid in toJids {
                await appStore.send(
                    .muc(
                        .sendInvite(
                            roomJid: roomJid,
                            fromJid: currentUserJid,
                            toJid: toJid,
                            reason: nil,
                            password: nil
                        )
                    )
                )
            }
        }
    }

    private func handleLeaveConfirm() {
        isWaitingLeaveCompletion = true
        Task {
            await appStore.send(.muc(.leaveRoom(roomJid: roomJid, reason: nil)))
        }
    }

    private func handleInviteFailuresStateUpdate(_ state: AppState) {
        guard !didShowInviteErrorAlert else { return }

        let selectedJids = chosenInviteContacts.map(\.jid)
        guard !selectedJids.isEmpty else { return }

        let inviteFailure = state.mucInvites.failures.last(where: { failure in
            failure.roomJid == roomJid &&
                failure.fromJid == currentUserJid &&
                selectedJids.contains(failure.toJid)
        })

        guard let inviteFailure else { return }
        showErrorAlert(reason: inviteFailure.reason)
        didShowInviteErrorAlert = true
    }

    private func handleDestroyStateUpdate(_ state: AppState) {
        guard isWaitingDestroyCompletion else { return }

        let key = MUCRoomDestroyState.Key(roomJid: roomJid, jid: currentUserJid)
        if case .failed(let reason)? = state.mucRoomDestroy.statusByKey[key] {
            showErrorAlert(reason: reason)
            isWaitingDestroyCompletion = false
            return
        }

        let roomStillExists = state.conversationsList.list.contains { conversation in
            conversation.participantJid == roomJid
        }
        guard !roomStillExists else { return }

        isWaitingDestroyCompletion = false
        router.dismissScreenStack()
    }

    private func handleLeaveStateUpdate(_ state: AppState) {
        // TODO: test changing affiliation to none as a member
        guard isWaitingLeaveCompletion else { return }

        let key = MUCRoomLeaveState.Key(roomJid: roomJid, jid: currentUserJid)
        if case .failed(let reason)? = state.mucRoomLeave.statusByKey[key] {
            showErrorAlert(reason: reason)
            isWaitingLeaveCompletion = false
            return
        }

        let roomStillExists = state.conversationsList.list.contains { conversation in
            conversation.participantJid == roomJid
        }
        guard !roomStillExists else { return }

        isWaitingLeaveCompletion = false
        router.dismissScreenStack()
    }

    private func showErrorAlert(reason: String) {
        router.showAlert(
            .alert,
            title: L10n.Global.Error.title,
            subtitle: reason
        ) {
            Button(L10n.Global.ok, role: .cancel) {}
        }
    }
}
