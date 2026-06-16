import another_tca_swift
import core_types

enum MUCReducer: Sendable {
    // swiftlint: disable function_body_length
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        
        switch action {
        case .muc(let mucAction):
            switch mucAction {
            case .createRoom(let roomJid, let ownerJid, let ownerNickName, let invitedJids, let inviteReason, let roomPassword):
                let normalizedRoomId = roomJid.lowercased()
                newState.createMUC.roomConfig = .init(
                    ownerJid: ownerJid,
                    ownerNickname: ownerNickName,
                    roomName: normalizedRoomId,
                    invitedJids: invitedJids,
                    inviteReason: inviteReason,
                    roomPassword: roomPassword
                )
                newState.createMUC.loadingState = .creatingRoom
                
                let keysToReset = invitedJids.map { MUCInvitesOutgoingState.Key(roomJid: normalizedRoomId, fromJid: ownerJid, toJid: $0) }
                for key in keysToReset {
                    newState.mucInvites.statusByKey[key] = .idle
                }
                newState.mucInvites.failures.removeAll { failure in
                    failure.roomJid == normalizedRoomId && failure.fromJid == ownerJid
                }
                
            case .roomCreatedAndLockedForConfig(let roomJid):
                guard case .creatingRoom = newState.createMUC.loadingState,
                    let config = newState.createMUC.roomConfig,
                    roomJid.hasPrefix("\(config.roomName)@") else {
                    break
                }
                
                let oldRoomName = config.roomName

                for toJid in config.invitedJids {
                    let oldKey = MUCInvitesOutgoingState.Key(roomJid: oldRoomName, fromJid: config.ownerJid, toJid: toJid)
                    let newKey = MUCInvitesOutgoingState.Key(roomJid: roomJid, fromJid: config.ownerJid, toJid: toJid)

                    if let oldStatus = newState.mucInvites.statusByKey.removeValue(forKey: oldKey) {
                        newState.mucInvites.statusByKey[newKey] = oldStatus
                    } else if newState.mucInvites.statusByKey[newKey] == nil {
                        newState.mucInvites.statusByKey[newKey] = .idle
                    }
                }
                
                newState.mucInvites.failures.removeAll { failure in
                    failure.roomJid == oldRoomName && failure.fromJid == config.ownerJid
                }
                
                newState.createMUC.roomConfig?.roomJid = roomJid
                newState.createMUC.loadingState = .configuringRoom
                
            case .roomCreatedAndConfigured(let roomJid):
                guard case .configuringRoom = newState.createMUC.loadingState,
                    let roomConfig = newState.createMUC.roomConfig,
                    roomConfig.roomJid == roomJid else {
                    break
                }
                
                if roomConfig.invitedJids.isEmpty {
                    newState.createMUC.loadingState = .done
                } else {
                    newState.createMUC.loadingState = .sendingInvites
                }
                
            case .createRoomFailed(let reason):
                newState.createMUC.loadingState = .failed(reason: reason)

            case .createFlowResolvedAsExistingRoom(let roomJid, let ownerJid):
                guard case .creatingRoom = newState.createMUC.loadingState,
                    let roomConfig = newState.createMUC.roomConfig,
                    roomConfig.ownerJid == ownerJid,
                    roomNameMatchesConfigured(roomName: roomJid, configuredRoomName: roomConfig.roomName) else {
                    break
                }
                
                newState.createMUC.roomConfig?.roomJid = roomJid
                newState.createMUC.loadingState = .done
                
            case .sendInvite(let roomJid, let fromJid, let toJid, _, _):
                let key = MUCInvitesOutgoingState.Key(roomJid: roomJid, fromJid: fromJid, toJid: toJid)
                newState.mucInvites.statusByKey[key] = .sending
                newState.mucInvites.failures.removeAll {
                    $0.roomJid == roomJid && $0.fromJid == fromJid && $0.toJid == toJid
                }
                
            case .inviteSendSucceeded(let roomJid, let fromJid, let toJid):
                let key = MUCInvitesOutgoingState.Key(roomJid: roomJid, fromJid: fromJid, toJid: toJid)
                newState.mucInvites.statusByKey[key] = .sent
                newState.mucInvites.failures.removeAll {
                    $0.roomJid == roomJid && $0.fromJid == fromJid && $0.toJid == toJid
                }

                // If we are in the create-room flow and all invites have finished, mark flow done.
                newState = handleInvitesIfFinishedSending(state: newState, roomJid: roomJid)

            case .inviteSendFailed(let roomJid, let fromJid, let toJid, let reason):
                let key = MUCInvitesOutgoingState.Key(roomJid: roomJid, fromJid: fromJid, toJid: toJid)
                newState.mucInvites.statusByKey[key] = .failed(reason: reason)
                newState.mucInvites.failures.removeAll {
                    $0.roomJid == roomJid && $0.fromJid == fromJid && $0.toJid == toJid
                }
                newState.mucInvites.failures.append(
                    .init(roomJid: roomJid, toJid: toJid, fromJid: fromJid, reason: reason)
                )
                
                newState = handleInvitesIfFinishedSending(state: newState, roomJid: roomJid)
                
            case .applyDefaultRoomConfig(let roomJid):
                guard let roomConfig = newState.createMUC.roomConfig,
                    roomConfig.roomJid == roomJid else {
                    break
                }
                
                newState.createMUC.loadingState = .configuringRoom

            case .roomConfigFetched(let roomJid, let payload):
                newState.mucRoomConfigPayloadByRoomJid[roomJid] = payload
                
            case .inviteReceived(let invitation):
                if !newState.receivedMucInvites.contains(invitation) {
                    newState.receivedMucInvites.append(invitation)
                }

                let key = MUCIncomingInvitesState.Key(invitation: invitation)
                if newState.mucIncomingInvites.statusByKey[key] == nil {
                    newState.mucIncomingInvites.statusByKey[key] = .idle
                }

            case .acceptInvite(let invitation, _):
                let key = MUCIncomingInvitesState.Key(invitation: invitation)
                newState.mucIncomingInvites.statusByKey[key] = .accepting

            case .declineInvite(let invitation, _):
                let key = MUCIncomingInvitesState.Key(invitation: invitation)
                newState.receivedMucInvites.removeAll { invite in
                    invite.roomJid == invitation.roomJid
                        && invite.from == invitation.from
                        && invite.to == invitation.to
                        && invite.kind == invitation.kind
                }
                newState.mucIncomingInvites.statusByKey.removeValue(forKey: key)
                
            case .leaveRoom(let roomJid, _):
                guard let selectedAccount = newState.accounts.list.first(where: { $0.isSelected }) else {
                    break
                }
                
                let key = MUCRoomLeaveState.Key(roomJid: roomJid, jid: selectedAccount.bareJidStr)
                newState.mucRoomLeave.statusByKey[key] = .leaving
                
            case .roomLeft(let roomJid, let jid, _):
                let key = MUCRoomLeaveState.Key(roomJid: roomJid, jid: jid)
                newState.mucRoomLeave.statusByKey.removeValue(forKey: key)

            case .roomLeaveFailed(let roomJid, let jid, let reason):
                let key = MUCRoomLeaveState.Key(roomJid: roomJid, jid: jid)
                newState.mucRoomLeave.statusByKey[key] = .failed(reason: reason)
                
            case .destroyRoom(let roomJid, _):
                guard let selectedAccount = newState.accounts.list.first(where: { $0.isSelected }) else {
                    break
                }
                
                let key = MUCRoomDestroyState.Key(roomJid: stripRoomJid(roomJid), jid: selectedAccount.bareJidStr)
                newState.mucRoomDestroy.statusByKey[key] = .destroying
                
            case .roomDestroyed(let roomJid, let jid, _):
                let key = MUCRoomDestroyState.Key(roomJid: stripRoomJid(roomJid), jid: jid)
                newState.mucRoomDestroy.statusByKey.removeValue(forKey: key)
                newState.mucRoomConfigPayloadByRoomJid.removeValue(forKey: stripRoomJid(roomJid))
                
            case .roomDestroyFailed(let roomJid, let jid, let reason):
                let key = MUCRoomDestroyState.Key(roomJid: roomJid, jid: jid)
                newState.mucRoomDestroy.statusByKey[key] = .failed(reason: reason)

            case .roomJoined(let roomJid, let toJid, _):
                let invitesToRemove = newState.receivedMucInvites.filter { invite in
                    invite.roomJid == roomJid && invite.to == toJid
                }
                newState.receivedMucInvites.removeAll { invite in
                    invite.roomJid == roomJid && invite.to == toJid
                }
                for invitation in invitesToRemove {
                    let key = MUCIncomingInvitesState.Key(invitation: invitation)
                    newState.mucIncomingInvites.statusByKey.removeValue(forKey: key)
                }

            case .roomJoinFailed(let roomJid, let toJid, let reason):
                let bareRoomJid = stripRoomJid(roomJid)
                let invites = newState.receivedMucInvites.filter { invite in
                    stripRoomJid(invite.roomJid) == bareRoomJid && invite.to == toJid
                }
                for invitation in invites {
                    let key = MUCIncomingInvitesState.Key(invitation: invitation)
                    newState.mucIncomingInvites.statusByKey[key] = .failed(reason: reason)
                }
                
            default:
                break
            }
            
        default:
            break
        }
        
        return newState
    }
    // swiftlint: enable function_body_length
    
    private static func handleInvitesIfFinishedSending(state: AppState, roomJid: String) -> AppState {
        var newState = state
        
        if case .sendingInvites = newState.createMUC.loadingState,
            let config = newState.createMUC.roomConfig,
            config.roomJid == roomJid {
            let allFinished = config.invitedJids.allSatisfy { jid in
                let key = MUCInvitesOutgoingState.Key(roomJid: roomJid, fromJid: config.ownerJid, toJid: jid)
                guard let status = newState.mucInvites.statusByKey[key] else { return false }
                
                switch status {
                case .sent, .failed:
                    return true
                    
                default:
                    return false
                }
            }
            
            if allFinished {
                newState.createMUC.loadingState = .done
            }
        }
        
        return newState
    }
        // swiftlint: disable function_body_length cyclomatic_complexity
    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .muc(let mucAction):
            switch mucAction {
            case .createRoom(let roomName, let ownerJid, let ownerNickname, _, _, _):
                return .just(
                    .clients(
                        .clientSend(
                            bareJid: ownerJid,
                            action: .muc(.room(.createRoom(nick: ownerNickname, config: RoomConfig(name: roomName))))
                        )))
                
            case .applyDefaultRoomConfig(let roomJid):
                guard let selectedAccount = state.accounts.list.first(where: { $0.isSelected }) else { return .none }
                return .just(.clients(
                    .clientSend(
                        bareJid: selectedAccount.bareJidStr,
                        action: .muc(.room(.acceptDefaultConfig(roomJid: roomJid)))
                    )
                ))

            case .requestRoomConfig(let roomJid):
                guard let selectedAccount = state.accounts.list.first(where: { $0.isSelected }) else {
                    return .none
                }

                return .just(.clients(
                    .clientSend(
                        bareJid: selectedAccount.bareJidStr,
                        action: .muc(.room(.requestConfiguration(roomJid: roomJid)))
                    )
                ))

            case .submitRoomConfig(let roomJid, let payload):
                guard let selectedAccount = state.accounts.list.first(where: { $0.isSelected }) else {
                    return .none
                }

                return .just(.clients(
                    .clientSend(
                        bareJid: selectedAccount.bareJidStr,
                        action: .muc(.room(.submitConfiguration(roomJid: roomJid, payload: payload)))
                    )
                ))

            case .cancelRoomConfig(let roomJid):
                guard let selectedAccount = state.accounts.list.first(where: { $0.isSelected }) else {
                    return .none
                }

                return .just(.clients(
                    .clientSend(
                        bareJid: selectedAccount.bareJidStr,
                        action: .muc(.room(.cancelConfiguration(roomJid: roomJid)))
                    )
                ))
                
            case .sendInvite(let roomJid, let fromJid, let toJid, let reason, let password):
                return .just(
                    .clients(
                        .clientSend(
                            bareJid: fromJid,
                            action: .muc(
                                .invitation(
                                    .sendInvitation(
                                        roomJid: roomJid,
                                        toJid: toJid,
                                        reason: reason,
                                        password: password
                                    )
                                )
                            )
                        )
                    )
                )
                
            case .declineInvite(let invitation, let reason):
                return .just(.clients(
                    .clientSend(
                        bareJid: invitation.to,
                        action:
                            .muc(.invitation(.declineInvitation(invitation: invitation, reason: reason)))
                    )))
                
            case .acceptInvite(let invitation, let nick):
                return .just(.clients(
                    .clientSend(
                        bareJid: invitation.to,
                        action:
                            .muc(.invitation(.acceptInvitation(invitation: invitation, nick: nick)))
                    )))
                
            case .leaveRoom(let roomJid, let reason):
                guard let selectedAccount = state.accounts.list.first(where: { $0.isSelected }) else {
                    return .none
                }
                
                return .just(.clients(
                    .clientSend(
                        bareJid: selectedAccount.bareJidStr,
                        action: .muc(.room(.leave(roomJid: roomJid, reason: reason)))
                    )
                ))
                
            case .destroyRoom(let roomJid, let reason):
                guard let selectedAccount = state.accounts.list.first(where: { $0.isSelected }) else {
                    return .none
                }
                
                return .just(.clients(
                    .clientSend(
                        bareJid: selectedAccount.bareJidStr,
                        action: .muc(.destroyRoom(roomJid: roomJid, reason: reason))
                    )
                ))
                
            default:
                return .none
            }
            
        case .clients(.clientAttached(let bareJid)):
            return .just(.clients(.clientSend(bareJid: bareJid, action: .muc(.invitation(.fetchStoredInvitations)))))
            
        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .connection(.error):
                guard let roomConfig = state.createMUC.roomConfig,
                    roomConfig.ownerJid == bareJid else {
                    return .none
                }

                switch state.createMUC.loadingState {
                case .creatingRoom, .configuringRoom:
                    await env.logger.log(
                        "muc.reducer",
                        .warn,
                        "Create room failed due to connection error",
                        [
                            "ownerJid": bareJid,
                            "roomName": roomConfig.roomName,
                            "loadingState": "\(state.createMUC.loadingState)"
                        ],
                        nil
                    )
                    // TODO: Localize this message.
                    return .just(.muc(.createRoomFailed(reason: "Connection lost while creating group. Please check your internet and try again.")))

                default:
                    return .none
                }

            case .muc(let mucEvent):
                switch mucEvent {
                case .roomCreatedAndLockedForConfig(let roomJid):
                    return .seq([
                        .muc(.roomCreatedAndLockedForConfig(roomJid: roomJid)),
                        .muc(.applyDefaultRoomConfig(roomJid: roomJid))
                    ])
                    
                case .joinedRoom(let roomJid, let nick):
                    let joinedFromAcceptedInvite = state.receivedMucInvites.contains { invite in
                        guard invite.roomJid == roomJid, invite.to == bareJid else {
                            return false
                        }
                        let key = MUCIncomingInvitesState.Key(invitation: invite)
                        guard let status = state.mucIncomingInvites.statusByKey[key] else { return false }
                        if case .accepting = status {
                            return true
                        }
                        return false
                    }

                    if joinedFromAcceptedInvite {
                        return .seq([
                            .muc(.roomJoined(roomJid: roomJid, toJid: bareJid, nick: nick)),
                            .conversationsList(.makeAndOpenGroupConversation(with: roomJid))
                        ])
                    } else {
                    return .seq([
                        .muc(.roomJoined(roomJid: roomJid, toJid: bareJid, nick: nick)),
                        .conversationsList(.ensureGroupConversation(roomJid: roomJid))
                    ])
                    }

                case .roomJoinResolved(let roomName, _, let resolution):
                    guard resolution == .joinedExistingRoom else {
                        return .none
                    }
                    
                    guard case .creatingRoom = state.createMUC.loadingState,
                        let config = state.createMUC.roomConfig,
                        config.ownerJid == bareJid,
                        roomNameMatchesConfigured(roomName: roomName, configuredRoomName: config.roomName) else {
                        return .none
                    }
                    
                    return .just(.muc(.createFlowResolvedAsExistingRoom(roomJid: roomName, ownerJid: bareJid)))
                    
                case .joinRoomFailed(let roomName, let error):
                    var actions: [AppAction] = [
                        .muc(
                            .roomJoinFailed(
                                roomJid: roomName,
                                toJid: bareJid,
                                reason: error.localizedDescription
                            )
                        )
                    ]

                    if let config = state.createMUC.roomConfig,
                        state.createMUC.loadingState == .creatingRoom,
                        config.ownerJid == bareJid {
                        if roomNameMatchesConfigured(roomName: roomName, configuredRoomName: config.roomName) {
                            actions.append(.muc(.createRoomFailed(reason: "\(error.localizedDescription)\n\(String(describing: error))")))
                        }
                    }

                    return actions.count == 1 ? .just(actions[0]) : .seq(actions)
                        
                case .occupantLeft(let roomJid, let occupant, _, _, let leaveReason):
                    guard occupant.isSelf else { return .none }
                    return .just(.muc(.roomLeft(roomJid: roomJid, jid: bareJid, leaveReason: leaveReason)))

                case .roomLeaveFailed(let roomJid, let reason):
                    return .just(.muc(.roomLeaveFailed(roomJid: roomJid, jid: bareJid, reason: reason)))

                    // MARK: - Invitation
                    
                case .invitationSent(let roomJid, let toJid):
                    let fromJid = determineFromJid(state: state, roomJid: roomJid, bareJid: bareJid)
                    return .just(
                        .muc(
                            .inviteSendSucceeded(
                                roomJid: roomJid,
                                fromJid: fromJid,
                                toJid: toJid
                            )
                        )
                    )
                    
                case .invitationAccepted:
                    return .none
                    
                case .outgoingInvitationDeclined(let invitation, let reason):
                    return .none
                    
                case .invitationSendFailed(let roomJid, let toJid, let error):
                    let fromJid = determineFromJid(state: state, roomJid: roomJid, bareJid: bareJid)
                    return .just(
                        .muc(
                            .inviteSendFailed(
                                roomJid: roomJid,
                                fromJid: fromJid,
                                toJid: toJid,
                                reason: error.localizedDescription)
                        )
                    )
                    
                case .creationConfigurationApplied(let roomJid):
                    guard state.createMUC.loadingState == .configuringRoom,
                        let roomConfig = state.createMUC.roomConfig,
                        roomConfig.roomJid == roomJid else {
                        return .none
                    }
                    
                    if roomConfig.invitedJids.isEmpty {
                        return .just(.muc(.roomCreatedAndConfigured(roomJid: roomJid)))
                    } else {
                        let inviteActions: [AppAction] = roomConfig.invitedJids.map { invitedJid in
                            .muc(.sendInvite(
                                roomJid: roomJid,
                                fromJid: roomConfig.ownerJid,
                                toJid: invitedJid,
                                reason: roomConfig.inviteReason,
                                password: roomConfig.roomPassword
                                ))
                        }
                        
                        return .seq([.muc(.roomCreatedAndConfigured(roomJid: roomJid))] + inviteActions)
                    }
                    
                case .creationConfigurationFailed(let roomJid, let error):
                    guard let config = state.createMUC.roomConfig,
                        config.roomJid == roomJid else {
                        return .none
                    }
                    
                    return .just(.muc(.createRoomFailed(reason: error.localizedDescription)))
                    
                case .configurationFetched(let roomJid, let payload):
                    return .just(.muc(.roomConfigFetched(roomJid: roomJid, payload: payload)))
                    
                case .configurationUpdated:
                    return .none
                    
                case .configurationFailed:
                    return .none
                    
                case .roomDestroyed(let roomJid, let reason):
                    return .just(.muc(.roomDestroyed(roomJid: roomJid, jid: bareJid, reason: reason)))
                    
                case .invitationReceived(let invitation):
                    return .just(.muc(.inviteReceived(invitation: invitation)))

                case .storedInvitationsFetched(let invitations):
                    if invitations.isEmpty {
                        return .none
                    } else {
                        let actions: [AppAction] = invitations.map { .muc(.inviteReceived(invitation: $0)) }
                        return .seq(actions)
                    }
                    
                case .adminActionFailed(let roomJid, let error):
                    return .just(.muc(.roomDestroyFailed(roomJid: roomJid, jid: bareJid, reason: error.localizedDescription)))
                    
                default:
                    return .none
                }
                
            default:
                return .none
            }
            
        default:
            return .none
        }
    }
    // swiftlint: enable function_body_length cyclomatic_complexity
    
    private static func determineFromJid(state: AppState, roomJid: String, bareJid: String) -> String {
        let fromJid: String
        if let config = state.createMUC.roomConfig, config.roomJid == roomJid {
            fromJid = config.ownerJid
        } else {
            fromJid = bareJid
        }
        
        return fromJid
    }
    
    private static func stripRoomJid(_ roomJid: String) -> String {
        guard let slashIndex = roomJid.firstIndex(of: "/") else { return roomJid }
        let bare = String(roomJid[..<slashIndex])
        return bare.isEmpty ? roomJid : bare
    }

    private static func roomNameMatchesConfigured(roomName: String, configuredRoomName: String) -> Bool {
        return roomName == configuredRoomName || roomName.hasPrefix("\(configuredRoomName)@")
    }
}
