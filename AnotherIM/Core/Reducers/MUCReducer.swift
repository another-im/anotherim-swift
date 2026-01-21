import another_tca_swift
import core_types

enum MUCReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        
        switch action {
        case .muc(let mucAction):
            // TODO: remove print statements
            print("check: muc action received: \(mucAction)")
            switch mucAction {
            case .createRoom(let roomJid, let ownerJid, let ownerNickName, let invitedJids, let inviteReason, let roomPassword):
                newState.createMUC.roomConfig = .init(
                    ownerJid: ownerJid,
                    ownerNickname: ownerNickName,
                    roomName: roomJid,
                    invitedJids: invitedJids,
                    inviteReason: inviteReason,
                    roomPassword: roomPassword
                )
                newState.createMUC.loadingState = .creatingRoom
                
                let keysToReset = invitedJids.map { MUCInvitesState.Key(roomJid: roomJid, fromJid: ownerJid, toJid: $0) }
                for key in keysToReset {
                    newState.mucInvites.statusByKey[key] = .idle
                }
                newState.mucInvites.failures.removeAll { failure in
                    failure.roomJid == roomJid && failure.fromJid == ownerJid
                }
                
            case .roomCreatedAndLockedForConfig(let roomJid, _):
                guard let config = newState.createMUC.roomConfig,
                    roomJid.hasPrefix("\(config.roomName)@") else {
                    break
                }
                
                newState.createMUC.roomConfig?.roomJid = roomJid
                newState.createMUC.loadingState = .configuringRoom
                
            case .roomCreatedAndConfigured(let roomJid):
                guard let roomConfig = newState.createMUC.roomConfig,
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
                
            case .sendInvite(let roomJid, let fromJid, let toJid, _, _):
                let key = MUCInvitesState.Key(roomJid: roomJid, fromJid: fromJid, toJid: toJid)
                newState.mucInvites.statusByKey[key] = .sending
                newState.mucInvites.failures.removeAll {
                    $0.roomJid == roomJid && $0.fromJid == fromJid && $0.toJid == toJid
                }

            case .inviteSendFailed(let roomJid, let fromJid, let toJid, let reason):
                let key = MUCInvitesState.Key(roomJid: roomJid, fromJid: fromJid, toJid: toJid)
                newState.mucInvites.statusByKey[key] = .failed(reason: reason)
                newState.mucInvites.failures.removeAll {
                    $0.roomJid == roomJid && $0.fromJid == fromJid && $0.toJid == toJid
                }
                newState.mucInvites.failures.append(
                    .init(roomJid: roomJid, toJid: toJid, fromJid: fromJid, reason: reason)
                )
                
            case .applyDefaultRoomConfig(let roomJid):
                guard let roomConfig = newState.createMUC.roomConfig,
                    roomConfig.roomJid == roomJid else {
                    break
                }
                
                newState.createMUC.loadingState = .configuringRoom
            }
            
        default:
            break
        }
        
        return newState
    }
        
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
                
            default:
                return .none
            }
            
        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .muc(let mucEvent):
                print("check: muc client event received: \(event)")
                switch mucEvent {
                case .roomCreatedAndLockedForConfig(let roomJid, let nick):
                    return .seq([
                        .muc(.roomCreatedAndLockedForConfig(roomJid: roomJid, nick: nick)),
                        .muc(.applyDefaultRoomConfig(roomJid: roomJid))
                    ])
                    
                case .joinedRoom(let roomJid, _):
                    // If we created the room, then we need to send invites
//                    guard let config = state.createMUC.roomConfig,
//                        config.roomName == roomJid,
//                        config.ownerJid == bareJid
//                    else {
//                        return .none
//                    }
//                    
//                    let inviteActions: [AppAction] = config.invitedJids.map { invitedJid in
//                        .muc(.sendInvite(roomJid: roomJid, fromJid: config.ownerJid, toJid: invitedJid, reason: nil, password: nil))
//                    }
//                    
//                    return .seq([.muc(.createRoomFinished)] + inviteActions)
                    return .none
                    
                case .joinRoomFailed(let roomName, let error):
                    guard let config = state.createMUC.roomConfig, config.roomName == roomName else {
                        return .none
                    }
                    
                    return .just(.muc(.createRoomFailed(reason: error.localizedDescription)))
                        
                        // invitation
                case .invitationSendFailed(let roomJid, let toJid, let error):
                    return .just(
                        .muc(
                            .inviteSendFailed(
                                roomJid: roomJid,
                                fromJid: bareJid,
                                toJid: toJid,
                                reason: error.localizedDescription)
                        )
                    )
                    
                case .creationConfigurationApplied(let roomJid):
                    guard let roomConfig = state.createMUC.roomConfig,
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
                    
                case .configurationForm(let roomJid, let form):
                    return .none
                    
                case .configurationUpdated(let roomJid):
                    return .none
                    
                case .configurationFailed(let roomJid, let error):
                    return .none
                    
                case .invitationReceived(_):
                    return .none
                    
                case .invitationAccepted(_):
                    return .none
                    
                case .invitationDeclined(_):
                    return .none
                    
                case .roomDestroyed(let roomJid, let reason):
                    return .none
                    
                default:
                    print("check: client event received in default: \(event)")
                    return .none
                }
                
            default:
                return .none
            }
            
        default:
            return .none
        }
    }
}
