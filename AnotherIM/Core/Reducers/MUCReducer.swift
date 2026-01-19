import another_tca_swift
import core_types

enum MUCReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        
        switch action {
        case .muc(let mucAction):
            switch mucAction {
            case .createRoom(let roomJid, let ownerJid, let ownerNickName, let invitedJids):
                newState.createMUC.roomConfig = .init(
                    ownerJid: ownerJid,
                    ownerNickname: ownerNickName,
                    roomName: roomJid,
                    invitedJids: invitedJids
                )
                newState.createMUC.loadingState = .creatingRoom
                
                let keysToReset = invitedJids.map { MUCInvitesState.Key(roomJid: roomJid, fromJid: ownerJid, toJid: $0) }
                for key in keysToReset {
                    newState.mucInvites.statusByKey[key] = .idle
                }
                newState.mucInvites.failures.removeAll { failure in
                    failure.roomJid == roomJid && failure.fromJid == ownerJid
                }
                
            case .roomCreatedAndLockedForConfig(let roomJid, let nick):
                newState.createMUC.loadingState = .configuringRoom
                
            case .createRoomFailed(reason: let reason):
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
                break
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
            case .createRoom(let roomName, let ownerJid, let ownerNickname, _):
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
                switch mucEvent {
                case .roomCreatedAndLockedForConfig(let roomJid, let nick):
                    return .just(.muc(.applyDefaultRoomConfig(roomJid: roomJid)))
                    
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
                        
                        // disco related
                        //                case .roomsDiscovered(let serviceJid, let rooms):
                        //                    return .none
                        //
                        //                case .userRooms(let jid, let rooms):
                        //                    return .none
                        //
                        //                case .roomInfo(let room):
                        //                    return .none
                        //
                        //                    // room management
                        //                case .roomDestroyed(let roomJid, let reason):
                        //                    return .none
                        //
                        //                case .configurationForm(let roomJid, let form):
                        //                    return .none
                        //
                        //                case .configurationUpdated(let roomJid):
                        //                    return .none
                        //
                        //                case .configurationFailed(let roomJid, let error):
                        //                    return .none
                        //
                        //                    // members management
                        //                case .roleChanged(let roomJid, let nick, let newRole):
                        //                    return .none
                        //
                        //                case .affiliationChanged(let roomJid, let jid, let newAffiliation):
                        //                    return .none
                        //
                        //                case .adminActionFailed(let roomJid, let error):
                        //                    return .none
                        //
                        //                case .occupantJoined(let roomJid, let occupant, let statusCodes):
                        //                    return .none
                        //
                        //                case .occupantUpdated(let roomJid, let occupant, let statusCodes):
                        //                    return .none
                        //
                        //                case .occupantLeft(let roomJid, let occupant, let actor, let reason, let statusCodes):
                        //                    return .none
                        //
                        //                case .left(let roomJid, let actor, let reason, let statusCodes):
                        //                    return .none
                        
                        // invitation
                case .invitationSendFailed(let roomJid, let toJid, let error):
                    return .just(.muc(.inviteSendFailed(roomJid: roomJid, fromJid: bareJid, toJid: toJid, reason: error.localizedDescription)))
                        
//                                        case .invitationReceived(let invitation):
//                                            return .none
//                        
//                                        case .invitationAccepted(let invitation):
//                                            return .none
                        //
                        //                case .invitationDeclined(let invitation):
                        //                    return .none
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
}
