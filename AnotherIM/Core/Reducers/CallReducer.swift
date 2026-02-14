import another_tca_swift
import Foundation

enum CallReducer: Sendable {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .call(.outgoing(.prepared(let call))):
            newState.callState.activeCall = call

        case .call(.outgoing(.reported)):
            newState.callState.activeCall?.status = .reported

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .call(.wrappers(let action)):
            switch action {
            case .initSystem:
                return await env.callSystem.events.map {
                    switch $0 {
                    case .startCallReported(let callId):
                        AppAction.call(.outgoing(.reported(callId)))

                    case .audioSessionActivated:
                        AppAction.call(.wrappers(.audioSession(enabled: true)))

                    case .audioSessionDeactivated:
                        AppAction.call(.wrappers(.audioSession(enabled: false)))
                    }
                }

            case .initWebRtc:
                return await env.webrtc.events.map {
                    switch $0 {
                    case .audioSessionConfigured:
                        if let call = state.callState.activeCall, call.direction == .outgoing {
                            await env.webrtc.generateOffer()
                        }
                        return AppAction.call(.empty)

                    case .generatedOffer(let offer):
                        // send offer sdp here
                        return AppAction.call(.empty)

                    default:
                        print("wrapper->reducer webrtc action", $0)
                        return AppAction.call(.empty)
                    }
                }

            case .audioSession(let enabled):
                await env.webrtc.configureAudioSession(enabled: enabled)
                return .none
            }

        case .call(.outgoing(.start(let jid, let media, let name))):
            let call = Call(
                callId: UUID(),
                peer: jid,
                name: name ?? jid,
                media: media,
                direction: .outgoing,
                status: .prepared
            )
            return .just(.call(.outgoing(.prepared(call))))

        case .call(.outgoing(.prepared(let call))):
            await env.callSystem.reportOutgoing(call: call)
            return .none

        case .call(.outgoing(.reported(let callId))):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call reducer", .error, "call id missmatch or not found", nil, nil)
                return .none
            }
            await env.logger.log("call reducer", .debug, "engage webrtc", nil, nil)
            await env.webrtc.start(hasVideo: call.media == .video)
            return .none

        // case .call(.initService):
        //     guard !state.call.isServiceInitialized else { return .none }
        //     await env.callService.engage()
        //
        //     return .just(.call(.serviceInitialized))
        //
        // case .call(.registerVideoHandle(let handle)):
        //     await env.callService.setCallVideoHandle(handle)
        //     return .none
        //
        // case .call(.serviceInitialized):
        //     return await env.callService.events.map { callEvent in
        //         switch callEvent {
        //         case .startCallReported(let callId):
        //             return .call(.outgoingReported(callId))
        //
        //         case .localSdpGenerated(let sdp):
        //             print(sdp)
        //             return .call(.temp)
        //
        //         case .localIceGenerated(let ice):
        //             print(ice)
        //             return .call(.temp)
        //         }
        //     }
        //
        // case .call(.prepareOutgoingCall(let jid, let media, let name)):
        //     let call = Call(
        //         callId: CallID(),
        //         peer: jid,
        //         name: name ?? jid,
        //         media: media,
        //         status: .prepared
        //     )
        //     return .just(.call(.outgoingCallPrepared(call)))
        //
        // case .call(.outgoingCallPrepared(let call)):
        //     if call.media == .video {
        //         // TODO: add unbind call when call is ended
        //         await env.callService.bindVideoBridge()
        //     }
        //     await env.callService.startOutgoing(call: call)
        //     return .none
        //
        // case .call(.outgoingReported(let callId)):
        //     guard let call = state.call.activeCall, call.callId == callId else {
        //         // TODO: check here
        //         return .none
        //     }
        //     await env.callService.webRtcBeginOutgoing(callId: call.callId, video: call.media == .video)
        //     return .none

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
