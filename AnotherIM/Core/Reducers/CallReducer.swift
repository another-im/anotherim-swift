import another_tca_swift
import Foundation

enum CallReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        // case .call(.startCall(let jid, _, _)):
        //     newState.call.praticipantJid = jid
        //     newState.call.status = .connecting

        default:
            break
        }
        return newState
    }

    static func middleware(state _: AppState, action: AppAction, env _: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        // case .call(.startCall(let jid, let medium, let name)):
        //     guard let owner = state.accounts.list.first?.bareJidStr else { return .none }
        //     await env.callManager.reportOutgoingCall(jid: jid, medium: medium, nickname: name)
        //     return .just(.clients(.clientSend(bareJid: owner, action: .call(.startCall(jid, medium)))))
        //
        // case .clients(.clientEventReceived(let bareJid, let event)):
        //     switch event {
        //     case .call(let callEvent):
        //         switch callEvent {
        //         case .permissionRequest(let needMic, let needCamera):
        //             var micGranted = false
        //             if needMic { micGranted = await CallPermissions.isMicrophoneGranted }
        //
        //             var cameraGranted = false
        //             if needCamera { cameraGranted = await CallPermissions.isCameraGranted }
        //
        //             return .just(.clients(.clientSend(bareJid: bareJid, action: .call(.updatePermissions(mic: micGranted, camera: cameraGranted)))))
        //         }
        //
        //     default:
        //         return .none
        //     }

        default:
            return .none
        }
    }
}
