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

        case .call(.outgoing(.sendPropose)):
            newState.callState.activeCall?.status = .reported

        case .call(.localVideoReady):
            newState.callState.activeCall?.isLocalVideoAvailable = true

        case .call(.remoteVideoReady):
            newState.callState.activeCall?.isRemoteVideoAvailable = true

        default:
            break
        }
        return newState
    }

    // swiftlint:disable:next function_body_length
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
                        return AppAction.call(.outgoing(.sendPropose))

                    case .generatedOffer(let offer):
                        return AppAction.call(.outgoing(.sendOffer(offer.sdp)))

                    case .remoteSdpApplied(let result):
                        if result == .failed {
                            await env.logger.log("call.reducer", .error, "remote sdp applying error", nil, nil)
                            return AppAction.call(.empty)
                        } else {
                            return AppAction.call(.empty)
                        }

                    case .generatedLocalCandidate(let candidate):
                        return AppAction.call(.outgoing(.sendLocalCandidate(
                            candidate.sdp,
                            candidate.sdpMid,
                            candidate.sdpMLineIndex
                        )))

                    case .remoteIceApplied(let result):
                        await env.logger.log("call.reducer", .debug, "wrapper->reducer remote ICE applied with result: \(result)", nil, nil)
                        return AppAction.call(.empty)

                    case .localVideoTrackReady:
                        await env.logger.log("call.reducer", .debug, "wrapper->reducer local video track ready", nil, nil)
                        return AppAction.call(.localVideoReady)

                    case .remoteVideoTrackReady:
                        await env.logger.log("call.reducer", .debug, "wrapper->reducer remote video track ready", nil, nil)
                        return AppAction.call(.remoteVideoReady)

                    default:
                        await env.logger.log("call.reducer", .error, "wrapper->reducer webrtc action", ["unhandled action": "\($0)"], nil)
                        return AppAction.call(.empty)
                    }
                }

            case .audioSession(let enabled):
                await env.webrtc.configureAudioSession(enabled: enabled)
                await env.logger.log("call.reducer", .debug, "activate audio session (isActive: \(enabled))", nil, nil)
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
                await env.logger.log("call.reducer", .error, "call id missmatch or not found", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "engage webrtc", nil, nil)
            await env.webrtc.start(hasVideo: call.media == .video)
            return .none

        case .call(.outgoing(.sendPropose)):
            await env.logger.log("call.reducer", .debug, "prepare send propose", nil, nil)
            guard let owner = state.accounts.list.first?.bareJidStr, let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown client", nil, nil)
                return .none
            }
            guard call.direction == .outgoing else {
                await env.logger.log("call.reducer", .error, "something wrong! proposing is only for outgoing calls", nil, nil)
                return .none
            }
            return .just(.clients(.clientSend(bareJid: owner, action: .jingle(.sendPropose(to: call.peer, media: call.media.rawValue)))))

        case .call(.outgoing(.prepareOffer)):
            await env.webrtc.generateOffer()
            return .none

        case .call(.outgoing(.sendOffer(let offer))):
            await env.logger.log("call.reducer", .debug, "prepare send offer", nil, nil)
            guard let owner = state.accounts.list.first?.bareJidStr, let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown client", nil, nil)
                return .none
            }
            guard call.direction == .outgoing else {
                await env.logger.log("call.reducer", .error, "something wrong! proposing is only for outgoing calls", nil, nil)
                return .none
            }
            return .just(.clients(.clientSend(bareJid: owner, action: .jingle(.sendOffer(offer)))))

        case .call(.outgoing(.gotAnswer(let sdpAnswer))):
            await env.logger.log("call.reducer", .debug, "trying to apply remote answer to webrtc", nil, nil)
            await env.webrtc.setRemoteSdp(.init(kind: .answer, sdp: sdpAnswer))
            return .none

        case .call(.outgoing(.sendLocalCandidate(let sdp, let sdpMid, let sdpMLineIndex))):
            guard let owner = state.accounts.list.first?.bareJidStr, let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown client", nil, nil)
                return .none
            }
            guard call.direction == .outgoing else {
                await env.logger.log("call.reducer", .error, "something wrong! proposing is only for outgoing calls", nil, nil)
                return .none
            }
            return .just(.clients(.clientSend(bareJid: owner, action: .jingle(.sendIceCandidate(sdp, sdpMid, sdpMLineIndex)))))

        case .call(.outgoing(.gotRemoteIce(let sdp, let sdpMid, let sdpMLineIndex))):
            await env.logger.log("call.reducer", .debug, "trying to apply remote ICE candidate to webrtc", nil, nil)
            await env.webrtc.setRemoteCandidate(.init(sdp: sdp, sdpMid: sdpMid, sdpMLineIndex: sdpMLineIndex))
            return .none

        // MARK: - Lib answers
        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .jingle(let event):
                switch event {
                case .proceed:
                    return .just(.call(.outgoing(.prepareOffer)))

                case .gotSdpAnswer(let sdpAnswer):
                    return .just(.call(.outgoing(.gotAnswer(sdpAnswer))))

                case .gotRemoteCandidate(let sdp, let sdpMid, let sdpMLineIndex):
                    return .just(.call(.outgoing(.gotRemoteIce(sdp, sdpMid, sdpMLineIndex))))
                }

            default:
                return .none
            }

        // MARK: rendering
        case .call(.attachLocalRenderer):
            await env.logger.log("call.reducer", .debug, "trying attach local renderer", nil, nil)
            await env.webrtc.tryAttachLocalRenderer()
            return .none

        case .call(.attachRemoteRenderer):
            await env.logger.log("call.reducer", .debug, "trying attach remote renderer", nil, nil)
            await env.webrtc.tryAttachRemoteRenderer()
            return .none

        // MARK: Skip others
        default:
            return .none
        }
    }
}
