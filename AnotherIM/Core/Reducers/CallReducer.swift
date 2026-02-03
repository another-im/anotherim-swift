import another_tca_swift
import Foundation

enum CallReducer: Sendable {
    static func reduce(state: AppState, action _: AppAction) -> AppState {
        state
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        guard let owner = state.accounts.list.first?.bareJidStr else { return .none }
        switch action {
        case .call(.startCall(let jid, let medium, let name)):
            await env.callManager.reportOutgoingCall(jid: jid, medium: medium, nickname: name)
            return .just(.clients(.clientSend(bareJid: owner, action: .call(.startCall(jid, medium)))))

        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .call(let callEvent):
                switch callEvent {
                case .permissionRequest(let needMic, let needCamera):
                    var micGranted = false
                    if needMic { micGranted = await CallPermissions.isMicrophoneGranted }

                    var cameraGranted = false
                    if needCamera { cameraGranted = await CallPermissions.isCameraGranted }

                    return .just(.clients(.clientSend(bareJid: owner, action: .call(.updatePermissions(mic: micGranted, camera: cameraGranted)))))
                }

            default:
                return .none
            }

        default:
            return .none
        }
    }
}
