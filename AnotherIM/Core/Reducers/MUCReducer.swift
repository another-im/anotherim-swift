import another_tca_swift

enum MUCReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        return state
    }
    
    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .muc(let mucAction):
            switch mucAction {
            case .createMUC(let chatName, let ownerJid, let invitedJids):
                // TODO: resolve owner nickname
                return .just(
                    .clients(
                        .clientSend(
                            bareJid: ownerJid,
                            action: .muc(.createInstantRoom(roomJid: chatName, nick: "Test_hardcoded nickname"))
                        )))
            }
            
        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .muc(let mucEvent):
                switch mucEvent {
                    // creating / joining room
                case .joinedRoom(roomJid: let roomJid, nick: let nick):
                    return .none
                    
                case .joinRoomFailed(roomJid: let roomJid, error: let error):
                    return .none
                    
                    // disco related
                case .roomsDiscovered(serviceJid: let serviceJid, rooms: let rooms):
                    return .none
                    
                case .userRooms(jid: let jid, rooms: let rooms):
                    return .none
                    
                case .roomInfo(room: let room):
                    return .none

                    // room management
                case .roomDestroyed(roomJid: let roomJid, reason: let reason):
                    return .none
                    
                case .configurationForm(roomJid: let roomJid, form: let form):
                    return .none
                    
                case .configurationUpdated(roomJid: let roomJid):
                    return .none
                    
                case .configurationFailed(roomJid: let roomJid, error: let error):
                    return .none
                    
                    // members management
                case .roleChanged(roomJid: let roomJid, nick: let nick, newRole: let newRole):
                    return .none
                    
                case .affiliationChanged(roomJid: let roomJid, jid: let jid, newAffiliation: let newAffiliation):
                    return .none
                    
                case .adminActionFailed(roomJid: let roomJid, error: let error):
                    return .none
                    
                case .occupantJoined(roomJid: let roomJid, occupant: let occupant, statusCodes: let statusCodes):
                    return .none
                    
                case .occupantUpdated(roomJid: let roomJid, occupant: let occupant, statusCodes: let statusCodes):
                    return .none
                    
                case .occupantLeft(roomJid: let roomJid, occupant: let occupant, actor: let actor, reason: let reason, statusCodes: let statusCodes):
                    return .none
                    
                case .left(roomJid: let roomJid, actor: let actor, reason: let reason, statusCodes: let statusCodes):
                    return .none
                    
                    // invitation
                case .invitationSendFailed(roomJid: let roomJid, toJid: let toJid, error: let error):
                    return .none
                    
                case .invitationReceived(_):
                    return .none
                    
                case .invitationAccepted(_):
                    return .none
                    
                case .invitationDeclined(_):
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
