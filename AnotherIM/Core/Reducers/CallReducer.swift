import another_tca_swift
import another_xmpp_swift
import CryptoKit
import Foundation

enum CallReducer {
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .call(.outgoing(.prepared(let call))):
            newState.callState.activeCall = call

        case .call(.outgoing(.reported)):
            newState.callState.activeCall?.status = .reported

        case .call(.outgoing(.sendPropose)):
            newState.callState.activeCall?.status = .ringing

        case .call(.outgoing(.sendOffer)):
            newState.callState.activeCall?.status = .connecting

        case .call(.video(.localVideoReady)):
            newState.callState.activeCall?.isLocalVideoAvailable = true

        case .call(.video(.remoteVideoReady)):
            newState.callState.activeCall?.isRemoteVideoAvailable = true

        case .call(.outgoing(.ready)):
            newState.callState.activeCall?.status = .connected

        case .call(.finishing(.jingleEnded(let reason))):
            newState.callState.activeCall?.status = .finished
            newState.callState.activeCall?.finishReason = reasonFromString(reason)

        case .call(.clean):
            newState.callState.activeCall = nil

        case .call(.incoming(.start(let from, let media, let callId, let owner))):
            newState.callState.activeCall = .init(
                callId: callId,
                ownerBareJid: owner,
                peer: from,
                name: from,
                media: media,
                direction: .incoming,
                status: .ringing
            )

        case .call(.incoming(.remoteFinish(let reason))):
            newState.callState.activeCall?.status = .finished
            newState.callState.activeCall?.finishReason = reasonFromString(reason)

        case .call(.incoming(.answered)):
            newState.callState.activeCall?.status = .connecting

        case .call(.control(.audioEnabled(let enabled))):
            newState.callState.activeCall?.isMuted = !enabled

        case .call(.control(.cameraPositionChanged(let camera))):
            newState.callState.activeCall?.videoRoute = camera

        case .call(.control(.videoChanged(let enabled))):
            newState.callState.activeCall?.isVideoEnabled = enabled

        case .call(.control(.speakerChanged(let enabled))):
            newState.callState.activeCall?.speakerEnabled = enabled

        default:
            break
        }
        return newState
    }

    static func middleware(state: AppState, action: AppAction, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .call(.wrappers(let action)):
            return await processWrappers(state: state, action: action, env: env)

        case .call(.outgoing(let action)):
            return await processOutgoing(state: state, action: action, env: env)

        case .call(.incoming(let action)):
            return await processIncoming(state: state, action: action, env: env)

        case .call(.ice(let action)):
            return await processIce(state: state, action: action, env: env)

        case .clients(.clientEventReceived(let bareJid, let event)):
            switch event {
            case .jingle(let event):
                return await processLib(state: state, bareJid: bareJid, event: event, env: env)

            default:
                return .none
            }

        case .call(.video(let action)):
            return await processVideo(state: state, action: action, env: env)

        case .call(.control(let action)):
            return await processControls(state: state, action: action, env: env)

        case .call(.finishing(let action)):
            return await processFinish(state: state, action: action, env: env)

        default:
            return .none
        }
    }
}

// MARK: - Wrappers actions handle
private extension CallReducer {
    static func processWrappers(state: AppState, action: AppAction.CallAction.Wrappers, env: AppEnvironment) async -> AsyncStream<AppAction> {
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

                case .callEnded:
                    AppAction.call(.finishing(.callKitEnded))

                case .callAnswered:
                    AppAction.call(.incoming(.answered))
                }
            }

        case .initWebRtc:
            return await env.webrtc.events.map {
                switch $0 {
                case .audioSessionConfigured:
                    return AppAction.call(.wrappers(.audioEngineReady))

                case .generatedOffer(let offer):
                    return AppAction.call(.outgoing(.sendOffer(offer.sdp)))

                case .remoteSdpApplied(let result):
                    if result == .failed {
                        await env.logger.log("call.reducer", .error, "remote sdp applying error", nil, nil)
                        return AppAction.call(.empty)
                    } else {
                        await env.webrtc.generateAnswer()
                        return AppAction.call(.empty)
                    }

                case .generatedLocalCandidate(let candidate):
                    return AppAction.call(.ice(.sendLocalCandidate(
                        candidate.sdp,
                        candidate.sdpMid,
                        candidate.sdpMLineIndex
                    )))

                case .connectionReady:
                    return AppAction.call(.outgoing(.ready))

                case .connectionBroken:
                    return AppAction.call(.finishing(.jingleEnded(reason: "err")))

                case .remoteIceApplied(let result):
                    await env.logger.log("call.reducer", .debug, "wrapper->reducer remote ICE applied with result: \(result)", nil, nil)
                    return AppAction.call(.empty)

                case .localVideoTrackReady:
                    await env.logger.log("call.reducer", .debug, "wrapper->reducer local video track ready", nil, nil)
                    return AppAction.call(.video(.localVideoReady))

                case .remoteVideoTrackReady:
                    await env.logger.log("call.reducer", .debug, "wrapper->reducer remote video track ready", nil, nil)
                    return AppAction.call(.video(.remoteVideoReady))

                case .generatedAnswer(let answer):
                    return AppAction.call(.incoming(.sendAnswer(answer.sdp)))

                case .audioStateChanged(let enabled):
                    return AppAction.call(.control(.audioEnabled(enabled)))

                case .videoSourceChanged(let position):
                    let camera: Call.VideoRoute = position == .front ? .front : .back
                    return AppAction.call(.control(.cameraPositionChanged(camera)))

                case .videoStateChanged(let enabled):
                    return AppAction.call(.control(.videoChanged(enabled: enabled)))

                case .speakerStateChanged(let enabled):
                    return AppAction.call(.control(.speakerChanged(enabled: enabled)))

                default:
                    await env.logger.log("call.reducer", .error, "wrapper->reducer webrtc action", ["unhandled action": "\($0)"], nil)
                    return AppAction.call(.empty)
                }
            }

        case .audioSession(let enabled):
            await env.webrtc.configureAudioSession(enabled: enabled)
            await env.logger.log("call.reducer", .debug, "activate audio session (isActive: \(enabled))", nil, nil)
            return .none

        case .audioEngineReady:
            guard let call = state.callState.activeCall else { return .none }
            guard call.status != .finished else { return .none }
            switch call.direction {
            case .outgoing:
                return .just(.call(.outgoing(.sendPropose)))

            case .incoming:
                return .none
            }
        }
    }
}

// MARK: - Outgoing actions handle
private extension CallReducer {
    static func processOutgoing(state: AppState, action: AppAction.CallAction.Outgoing, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .start(let jid, let media, let name, let owner):
            let call = Call(
                callId: UUID(),
                ownerBareJid: owner,
                peer: jid,
                name: name ?? jid,
                media: media,
                direction: .outgoing,
                status: .prepared
            )
            return .just(.call(.outgoing(.prepared(call))))

        case .prepared(let call):
            await env.callSystem.reportOutgoing(call: call)
            return .none

        case .reported(let callId):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .error, "call id missmatch or not found", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "engage webrtc", nil, nil)
            await env.webrtc.start(hasVideo: call.media == .video)
            return .none

        case .sendPropose:
            guard let call = state.callState.activeCall else { return .none }
            guard call.status != .finished else { return .none }
            guard call.direction == .outgoing else { return .none }

            await env.logger.log("call.reducer", .debug, "prepare send propose", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.startOutgoing(to: call.peer, media: .init(rawValue: call.media.rawValue) ?? .audio))
            )))

        case .prepareOffer:
            await env.webrtc.generateOffer()
            return .none

        case .sendOffer(let offer):
            await env.logger.log("call.reducer", .debug, "prepare send offer", nil, nil)
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            guard call.direction == .outgoing else {
                await env.logger.log("call.reducer", .error, "something wrong! proposing is only for outgoing calls", nil, nil)
                return .none
            }
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.submitLocalOffer(offer))
            )))

        case .gotAnswer(let sdpAnswer):
            await env.logger.log("call.reducer", .debug, "trying to apply remote answer to webrtc", nil, nil)
            await env.webrtc.setRemoteSdp(.init(kind: .answer, sdp: sdpAnswer))
            return .none

        default:
            return .none
        }
    }
}

// MARK: - Incoming actions handle
private extension CallReducer {
    static func processIncoming(state: AppState, action: AppAction.CallAction.Incoming, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .start(let from, _, _, let owner):
            await env.logger.log("call.reducer", .debug, "Process incoming call from \(from), for \(owner)", nil, nil)
            guard let call = state.callState.activeCall else { return .none }
            await env.callSystem.reportIncoming(call: call)
            return .none

        case .sendRinging:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "send ringing to incoming contact", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.reportIncomingRinging)
            )))

        case .remoteFinish(let reason):
            guard let call = state.callState.activeCall else { return .none }
            await env.callSystem.endCall(call: call)
            return .none

        case .sendBusy:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "send busy to incoming contact", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.declineIncomingBusy)
            )))

        case .answered:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            await env.webrtc.start(hasVideo: call.media == .video)
            await env.logger.log("call.reducer", .debug, "send proceed to incoming contact", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.acceptIncoming)
            )))

        case .sendAnswer(let answer):
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "send sdp answer incoming contact", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.submitLocalAnswer(answer))
            )))
        }
    }
}

// MARK: - ICE candidates actions handle
private extension CallReducer {
    static func processIce(state: AppState, action: AppAction.CallAction.Ice, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .sendLocalCandidate(let sdp, let sdpMid, let sdpMLineIndex):
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.sendLocalIceCandidate(sdp, sdpMid, sdpMLineIndex))
            )))

        case .gotRemoteIce(let sdp, let sdpMid, let sdpMLineIndex):
            await env.logger.log("call.reducer", .debug, "trying to apply remote ICE candidate to webrtc", nil, nil)
            await env.webrtc.setRemoteCandidate(.init(sdp: sdp, sdpMid: sdpMid, sdpMLineIndex: sdpMLineIndex))
            return .none
        }
    }
}

// MARK: - Client/Lib actions handle
private extension CallReducer {
    static func processLib(state: AppState, bareJid: String, event: another_xmpp_swift.ClientEvent.Jingle, env: AppEnvironment) async -> AsyncStream<AppAction> {
        // check
        if let activeCall = state.callState.activeCall {
            switch event {
            case .incomingProposal:
                break

            default:
                guard activeCall.ownerBareJid == bareJid else {
                    await env.logger.log("call.reducer", .debug, "drop jingle event for another local account", ["event": "\(event)", "eventOwner": bareJid, "activeCallOwner": activeCall.ownerBareJid], nil)
                    return .none
                }
            }
        }
        // process
        switch event {
        case .incomingRinging:
            return .none

        case .incomingProceed:
            return .just(.call(.outgoing(.prepareOffer)))

        case .incomingAnswer(let sdpAnswer):
            return .just(.call(.outgoing(.gotAnswer(sdpAnswer))))

        case .remoteIceCandidate(let sdp, let sdpMid, let sdpMLineIndex):
            return .just(.call(.ice(.gotRemoteIce(sdp, sdpMid, sdpMLineIndex))))

        case .ended(let reason):
            return .just(.call(.finishing(.jingleEnded(reason: reason))))

        case .incomingProposal(let from, let media, let sid):
            guard let media = Call.Media(rawValue: media.rawValue) else { return .none }
            let callId = callIdFromIncomingSid(sid)

            return .seq([
                .call(.incoming(.start(from, media, callId, bareJid))),
                .call(.incoming(.sendRinging))
            ])

        case .incomingOffer(let offer):
            let offer = WebRTCWrapper.SdpDTO(kind: .offer, sdp: offer)
            await env.webrtc.setRemoteSdp(offer)
            return .none
        }
    }
}

// MARK: - Video rendering actions handle
private extension CallReducer {
    static func processVideo(state _: AppState, action: AppAction.CallAction.Video, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .attachLocalRenderer:
            await env.logger.log("call.reducer", .debug, "trying attach local renderer", nil, nil)
            await env.webrtc.tryAttachLocalRenderer()
            return .none

        case .attachRemoteRenderer:
            await env.logger.log("call.reducer", .debug, "trying attach remote renderer", nil, nil)
            await env.webrtc.tryAttachRemoteRenderer()
            return .none

        default:
            return .none
        }
    }
}

// MARK: - Controls actions handle
private extension CallReducer {
    static func processControls(state: AppState, action: AppAction.CallAction.Control, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .endCall:
            return .just(.call(.finishing(.endPressed)))

        case .mute:
            await env.webrtc.muteAudio()
            return .none

        case .audioEnabled:
            return .none

        case .unmute:
            await env.webrtc.unmuteAudio()
            return .none

        case .switchCamera:
            switch state.callState.activeCall?.videoRoute {
            case .front:
                await env.webrtc.startCaptureLocalVideo(cameraPosition: .back)

            case .back:
                await env.webrtc.startCaptureLocalVideo(cameraPosition: .front)

            default:
                await env.webrtc.startCaptureLocalVideo(cameraPosition: .front)
            }
            return .none

        case .cameraPositionChanged, .speakerChanged, .videoChanged:
            return .none

        case .switchSpeaker:
            if state.callState.activeCall?.speakerEnabled ?? true {
                await env.webrtc.speakerOff()
            } else {
                await env.webrtc.speakerOn()
            }
            return .none

        case .enableVideo:
            await env.webrtc.showVideo()
            return .none

        case .disableVideo:
            await env.webrtc.hideVideo()
            return .none
        }
    }
}

// MARK: - Call finish actions handle
private extension CallReducer {
    static func processFinish(state: AppState, action: AppAction.CallAction.Finishing, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .endPressed:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "end pressed, sending end session to participant", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.hangup)
            )))

        case .jingleEnded(let reason):
            guard let call = state.callState.activeCall else { return .none }
            await env.logger.log("call.reducer", .debug, "jingle reported end with '\(reason)'", nil, nil)
            await env.logger.log("call.reducer", .debug, "ending via callkit", nil, nil)

            switch call.direction {
            case .outgoing:
                await env.callSystem.endCall(call: call)
                return .none

            case .incoming:
                return .just(.call(.incoming(.remoteFinish(reason: reason))))
            }

        case .callKitEnded:
            guard let call = state.callState.activeCall else { return .none }
            switch call.direction {
            case .incoming:
                if call.status == .ringing {
                    return .seq([
                        .call(.incoming(.sendBusy)),
                        .call(.clean)
                    ])
                } else {
                    await env.webrtc.stop()
                    switch state.callState.activeCall?.finishReason {
                    case .busy, .connectivityError:
                        return .just(.call(.clean))

                    case .ended, .retracted:
                        _ = try? await Task.sleep(for: .seconds(1))
                        return .just(.call(.clean))

                    default:
                        return .none
                    }
                }

            case .outgoing:
                await env.webrtc.stop()
                switch state.callState.activeCall?.finishReason {
                case .ended, .retracted:
                    _ = try? await Task.sleep(for: .seconds(1))
                    return .just(.call(.clean))

                default:
                    return .none
                }
            }
        }
    }
}

// MARK: - Helpers
private func reasonFromString(_ reason: String) -> Call.FinishReason {
    switch reason {
    case "success":
        .ended

    case "retract":
        .retracted

    case "busy":
        .busy

    case "cancel":
        .retracted

    default:
        .connectivityError
    }
}

private func callIdFromIncomingSid(_ sid: String) -> UUID {
    if let uuid = UUID(uuidString: sid) {
        return uuid
    }

    var bytes = Array(SHA256.hash(data: Data(sid.utf8)).prefix(16))
    bytes[6] = (bytes[6] & 0x0F) | 0x50
    bytes[8] = (bytes[8] & 0x3F) | 0x80

    return UUID(uuid: (
        bytes[0], bytes[1], bytes[2], bytes[3],
        bytes[4], bytes[5], bytes[6], bytes[7],
        bytes[8], bytes[9], bytes[10], bytes[11],
        bytes[12], bytes[13], bytes[14], bytes[15]
    ))
}
