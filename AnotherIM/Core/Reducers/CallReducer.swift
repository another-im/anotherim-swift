import another_tca_swift
import Foundation

enum CallReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .call(.serviceInitialized):
            newState.call.isServiceInitialized = true

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .call(.initService):
            guard !state.call.isServiceInitialized else { return .none }
            await env.callService.engage()

            return .just(.call(.serviceInitialized))

        case .call(.serviceInitialized):
            return await env.callService.events.map { callEvent in
                print(callEvent)
                return AppAction.call(.temp)
            }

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
