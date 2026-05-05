import another_tca_swift
import another_xmpp_swift
import CryptoKit
import Foundation

enum CallReducer {
    // swiftlint:disable:next cyclomatic_complexity
    static func reduce(state: AppState, action: AppAction) -> AppState {
        var newState = state
        switch action {
        case .call(.outgoing(.preparing(let call))):
            newState.callState.activeCall = call

        case .call(.outgoing(.prepared(let call))):
            guard let activeCall = newState.callState.activeCall else { break }
            guard activeCall.session == call.session else { break }
            guard activeCall.status != .ending, activeCall.status != .finished else { break }
            var preparedCall = call
            preparedCall.isCallKitStartRequested = true
            newState.callState.activeCall = preparedCall

        case .call(.outgoing(.reported(let callId))):
            if newState.callState.activeCall?.callId == callId {
                newState.callState.activeCall?.status = .reported
                newState.callState.activeCall?.isKnownToCallKit = true
            }

        case .call(.outgoing(.reportFailed(let callId, _))):
            guard let call = newState.callState.activeCall, call.callId == callId else {
                break
            }
            newState.callState.activeCall = call.withTerminalReason(.callKitFailed)

        case .call(.outgoing(.sendPropose)):
            newState.callState.activeCall?.status = .ringing

        case .call(.outgoing(.sendOffer(let session, _))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.status = .connecting
            }

        case .call(.video(.localVideoAvailabilityChanged(let session, let value))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.isLocalVideoAvailable = value
            }

        case .call(.video(.remoteVideoAvailabilityChanged(let session, let value))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.isRemoteVideoAvailable = value
            }

        case .call(.outgoing(.ready(let session))):
            guard let call = newState.callState.activeCall, call.session == session else {
                break
            }
            newState.callState.activeCall = call.withConnectedStatus()

        case .call(.finishing(.callKitEndRequested(let callId))):
            guard let call = newState.callState.activeCall, call.callId == callId else { break }
            var updatedCall = call
            updatedCall.isCallKitEndRequested = true
            if updatedCall.status != .finished {
                updatedCall = updatedCall.withEndingStatus()
            }
            newState.callState.activeCall = updatedCall

        case .call(.finishing(.jingleEnded(let reason))):
            if let call = newState.callState.activeCall {
                newState.callState.activeCall = call.withTerminalReason(
                    resolvedFinishReason(reason, call: call)
                )
            }

        case .call(.finishing(.webRtcConnectionBroken(let session))):
            if let call = newState.callState.activeCall, call.session == session {
                newState.callState.activeCall?.status = .finished
                newState.callState.activeCall?.finishReason = resolvedFinishReason("err", call: call)
            }

        case .call(.finishing(.permissionDenied(let session))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.status = .finished
                newState.callState.activeCall?.finishReason = .permissionDenied
            }

        case .call(.finishing(.endPressed)):
            if let call = newState.callState.activeCall {
                newState.callState.activeCall = call.withEndingStatus()
            }

        case .call(.finishing(.callKitEnded(let callId))):
            guard let call = newState.callState.activeCall, call.callId == callId else { break }
            guard call.status != .finished else { break }
            newState.callState.activeCall = call.withEndingStatus()

        case .call(.clean):
            newState.callState.activeCall = nil

        case .call(.incoming(.start(from: let from, media: let media, callId: let callId, sid: let sid, ownerBareJid: let owner))):
            newState.callState.activeCall = .init(
                callId: callId,
                sid: sid,
                ownerBareJid: owner,
                peer: from,
                name: from,
                media: media,
                direction: .incoming,
                status: .ringing
            )

        case .call(.incoming(.reported(let callId))):
            if newState.callState.activeCall?.callId == callId {
                newState.callState.activeCall?.isKnownToCallKit = true
            }

        case .call(.incoming(.sendRinging)):
            newState.callState.activeCall?.isCallKitStartRequested = true

        case .call(.incoming(.reportFailed(let callId, _))):
            guard let call = newState.callState.activeCall, call.callId == callId else {
                break
            }
            newState.callState.activeCall = call.withTerminalReason(.callKitFailed)

        case .call(.incoming(.remoteFinish(let reason))):
            if let call = newState.callState.activeCall {
                newState.callState.activeCall?.status = .finished
                newState.callState.activeCall?.finishReason = resolvedFinishReason(reason, call: call)
            }

        case .call(.incoming(.answered(let callId))):
            if newState.callState.activeCall?.callId == callId {
                newState.callState.activeCall?.status = .connecting
            }

        case .call(.control(.audioEnabled(let session, let enabled))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.isMuted = !enabled
            }

        case .call(.control(.cameraPositionChanged(let session, let camera))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.videoRoute = camera
            }

        case .call(.control(.videoChanged(let session, let enabled))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.isVideoEnabled = enabled
            }

        case .call(.control(.speakerChanged(let session, let enabled))):
            if newState.callState.activeCall?.session == session {
                newState.callState.activeCall?.speakerEnabled = enabled
            }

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

private extension CallReducer {
    static func processWrappers(state _: AppState, action: AppAction.CallAction.Wrappers, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .initSystem:
            return await env.callSystem.events.map {
                switch $0 {
                case .startCallReported(let callId):
                    AppAction.call(.outgoing(.reported(callId)))

                case .incomingCallReported(let callId):
                    AppAction.call(.incoming(.reported(callId)))

                case .audioSessionActivated:
                    AppAction.call(.wrappers(.audioSession(enabled: true)))

                case .audioSessionDeactivated:
                    AppAction.call(.wrappers(.audioSession(enabled: false)))

                case .callEnded(let callId):
                    AppAction.call(.finishing(.callKitEnded(callId)))

                case .callAnswered(let callId):
                    AppAction.call(.incoming(.answered(callId)))

                case .startCallReportFailed(let callId, let reason):
                    AppAction.call(.outgoing(.reportFailed(callId, reason)))

                case .incomingCallReportFailed(let callId, let reason):
                    AppAction.call(.incoming(.reportFailed(callId, reason)))

                case .endCallRequested(let callId):
                    AppAction.call(.finishing(.callKitEndRequested(callId)))

                case .endCallRequestFailed(let callId, let reason):
                    AppAction.call(.finishing(.callKitEndRequestFailed(callId, reason)))

                case .providerReset:
                    AppAction.call(.finishing(.callKitProviderReset))

                case .actionTimedOut(let callId):
                    AppAction.call(.finishing(.callKitActionTimedOut(callId)))
                }
            }

        case .initWebRtc:
            return await env.webrtc.events.map {
                switch $0 {
                case .audioSessionConfigured:
                    return AppAction.call(.wrappers(.audioEngineReady))

                case .generatedOffer(let session, let offer):
                    return AppAction.call(.outgoing(.sendOffer(session, offer.sdp)))

                case .remoteOfferApplied(let session, let result):
                    if result == .failed {
                        await env.logger.log("call.reducer", .error, "remote offer applying error", ["sid": session.sid], nil)
                        return AppAction.call(.finishing(.webRtcConnectionBroken(session)))
                    }
                    await env.webrtc.generateAnswer(session: session)
                    return AppAction.call(.empty)

                case .remoteAnswerApplied(let session, let result):
                    if result == .failed {
                        await env.logger.log("call.reducer", .error, "remote answer applying error", ["sid": session.sid], nil)
                        return AppAction.call(.finishing(.webRtcConnectionBroken(session)))
                    }
                    return AppAction.call(.empty)

                case .generatedLocalCandidate(let session, let candidate):
                    return AppAction.call(.ice(.sendLocalCandidate(
                        session,
                        candidate.sdp,
                        candidate.sdpMid,
                        candidate.sdpMLineIndex
                    )))

                case .connectionReady(let session):
                    return AppAction.call(.outgoing(.ready(session)))

                case .connectionBroken(let session):
                    return AppAction.call(.finishing(.webRtcConnectionBroken(session)))

                case .remoteIceApplied(let session, let result):
                    if result == .failed {
                        await env.logger.log("call.reducer", .error, "wrapper->reducer remote ICE apply failed", ["sid": session.sid], nil)
                        return AppAction.call(.finishing(.webRtcConnectionBroken(session)))
                    }
                    return AppAction.call(.empty)

                case .localVideoAvailabilityChanged(let session, let value):
                    return AppAction.call(.video(.localVideoAvailabilityChanged(session, value)))

                case .remoteVideoAvailabilityChanged(let session, let value):
                    return AppAction.call(.video(.remoteVideoAvailabilityChanged(session, value)))

                case .generatedAnswer(let session, let answer):
                    return AppAction.call(.incoming(.sendAnswer(session, answer.sdp)))

                case .audioStateChanged(let session, let enabled):
                    return AppAction.call(.control(.audioEnabled(session, enabled)))

                case .videoSourceChanged(let session, let position):
                    let camera: Call.VideoRoute = position == .front ? .front : .back
                    return AppAction.call(.control(.cameraPositionChanged(session, camera)))

                case .videoStateChanged(let session, let enabled):
                    return AppAction.call(.control(.videoChanged(session, enabled)))

                case .speakerStateChanged(let session, let enabled):
                    return AppAction.call(.control(.speakerChanged(session, enabled)))

                case .hasStarted, .hasStopped:
                    return AppAction.call(.empty)
                }
            }

        case .audioSession(let enabled):
            await env.webrtc.configureAudioSession(enabled: enabled)
            await env.logger.log("call.reducer", .debug, "activate audio session (isActive: \(enabled))", nil, nil)
            return .none

        case .audioEngineReady:
            return .none
        }
    }
}

private extension CallReducer {
    static func processOutgoing(state: AppState, action: AppAction.CallAction.Outgoing, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .start(let jid, let media, let name, let owner):
            if let activeCall = state.callState.activeCall, activeCall.status != .finished {
                await env.logger.log("call.reducer", .debug, "drop outgoing start because active call is not finished", ["sid": activeCall.sid, "status": "\(activeCall.status)"], nil)
                return .none
            }

            let callId = UUID()
            let call = Call(
                callId: callId,
                sid: callId.uuidString,
                ownerBareJid: owner,
                peer: jid,
                name: name ?? jid,
                media: media,
                direction: .outgoing,
                status: .preparing
            )

            return outgoingPermissionFlow(call: call, env: env)

        case .preparing:
            return .none

        case .prepared(let call):
            await env.callSystem.reportOutgoing(call: call)
            return .none

        case .reported(let callId):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .error, "call id mismatch or not found", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "engage webrtc", nil, nil)
            await env.webrtc.start(session: call.session, hasVideo: call.media == .video)
            return .just(.call(.outgoing(.sendPropose)))

        case .reportFailed(let callId, let reason):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .debug, "drop outgoing report failure for unknown call", ["callId": "\(callId)"], nil)
                return .none
            }

            await env.logger.log("call.reducer", .error, "outgoing call report failed", ["error": reason], nil)
            await env.webrtc.stop(session: call.session)
            return await cleanupAfterTerminalState(call.withTerminalReason(.callKitFailed))

        case .sendPropose:
            guard let call = state.callState.activeCall else { return .none }
            guard call.status != .finished else { return .none }
            guard call.direction == .outgoing else { return .none }
            await env.logger.log("call.reducer", .debug, "prepare send propose", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.startOutgoing(
                    to: call.peer,
                    sid: call.sid,
                    media: .init(rawValue: call.media.rawValue) ?? .audio
                ))
            )))

        case .prepareOffer:
            guard let call = state.callState.activeCall else { return .none }
            await env.webrtc.generateOffer(session: call.session)
            return .none

        case .sendOffer(let session, let offer):
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            guard call.session == session else {
                await env.logger.log("call.reducer", .debug, "drop local offer for stale WebRTC session", ["eventSid": session.sid, "activeSid": call.sid], nil)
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
            guard let call = state.callState.activeCall else { return .none }
            await env.webrtc.setRemoteSdp(.init(kind: .answer, sdp: sdpAnswer), session: call.session)
            return .none

        case .ready:
            return .none
        }
    }

    static func outgoingPermissionFlow(call: Call, env: AppEnvironment) -> AsyncStream<AppAction> {
        AsyncStream { continuation in
            continuation.yield(.call(.outgoing(.preparing(call))))
            let task = Task {
                let hasPermissions = await hasPermissions(for: call.media)
                if hasPermissions {
                    var preparedCall = call
                    preparedCall.status = .prepared
                    continuation.yield(.call(.outgoing(.prepared(preparedCall))))
                } else {
                    await env.logger.log("call.reducer", .error, "outgoing call permissions denied", ["media": call.media.rawValue, "sid": call.sid], nil)
                    continuation.yield(.call(.finishing(.permissionDenied(call.session))))
                }
                continuation.finish()
            }
            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    static func hasPermissions(for media: Call.Media) async -> Bool {
        let hasMicrophone = await CallPermissions.isMicrophoneGranted
        guard hasMicrophone else { return false }

        guard media == .video else { return true }
        return await CallPermissions.isCameraGranted
    }
}

private extension CallReducer {
    static func processIncoming(state: AppState, action: AppAction.CallAction.Incoming, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .start(from: let from, media: _, callId: _, sid: _, ownerBareJid: let owner):
            await env.logger.log("call.reducer", .debug, "Process incoming call from \(from), for \(owner)", nil, nil)
            guard let call = state.callState.activeCall else { return .none }
            await env.callSystem.reportIncoming(call: call)
            return .none

        case .reported:
            return .none

        case .reportFailed(let callId, let reason):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .debug, "drop incoming report failure for unknown call", ["callId": "\(callId)"], nil)
                return .none
            }

            await env.logger.log("call.reducer", .error, "incoming call report failed", ["error": reason], nil)
            await env.webrtc.stop(session: call.session)

            return .seq([
                .call(.incoming(.sendReject)),
                .call(.clean)
            ])

        case .sendRinging:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.reportIncomingRinging)
            )))

        case .remoteFinish(let reason):
            guard let call = state.callState.activeCall else { return .none }
            await env.logger.log("call.reducer", .debug, "remote finish requested: \(reason)", nil, nil)
            return await requestCallKitEndIfNeeded(call: call, env: env)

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

        case .sendReject:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            await env.logger.log("call.reducer", .debug, "send reject to incoming contact", nil, nil)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.declineIncoming)
            )))

        case .sendDecline:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.declineIncoming)
            )))

        case .answered(let callId):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .debug, "drop call answered for unknown call id", ["callId": "\(callId)"], nil)
                return .none
            }
            guard await hasPermissions(for: call.media) else {
                await env.logger.log("call.reducer", .error, "incoming call permissions denied", ["media": call.media.rawValue, "sid": call.sid], nil)
                return .seq([
                    .call(.incoming(.sendDecline)),
                    .call(.finishing(.permissionDenied(call.session)))
                ])
            }
            await env.webrtc.start(session: call.session, hasVideo: call.media == .video)
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.acceptIncoming)
            )))

        case .sendAnswer(let session, let answer):
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            guard call.session == session else {
                await env.logger.log("call.reducer", .debug, "drop local answer for stale WebRTC session", ["eventSid": session.sid, "activeSid": call.sid], nil)
                return .none
            }
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.submitLocalAnswer(answer))
            )))
        }
    }
}

private extension CallReducer {
    static func processIce(state: AppState, action: AppAction.CallAction.Ice, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .sendLocalCandidate(let session, let sdp, let sdpMid, let sdpMLineIndex):
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "unknown call", nil, nil)
                return .none
            }
            guard call.session == session else {
                await env.logger.log("call.reducer", .debug, "drop local ICE for stale WebRTC session", ["eventSid": session.sid, "activeSid": call.sid], nil)
                return .none
            }
            return .just(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.sendLocalIceCandidate(sdp, sdpMid, sdpMLineIndex))
            )))

        case .gotRemoteIce(let sdp, let sdpMid, let sdpMLineIndex):
            guard let call = state.callState.activeCall else { return .none }
            await env.webrtc.setRemoteCandidate(
                .init(sdp: sdp, sdpMid: sdpMid, sdpMLineIndex: sdpMLineIndex),
                session: call.session
            )
            return .none
        }
    }
}

private extension CallReducer {
    static func processLib(state: AppState, bareJid: String, event: another_xmpp_swift.ClientEvent.Jingle, env: AppEnvironment) async -> AsyncStream<AppAction> {
        if let activeCall = state.callState.activeCall {
            switch event {
            case .incomingProposal(let from, _, let sid):
                if activeCall.status == .finished {
                    break
                }

                if activeCall.ownerBareJid == bareJid, activeCall.sid == sid {
                    await env.logger.log("call.reducer", .debug, "drop duplicate incoming proposal for current call", ["sid": sid, "from": from], nil)
                    return .none
                }

                await env.logger.log(
                    "call.reducer",
                    .debug,
                    "send busy for incoming proposal while another call is active",
                    [
                        "eventOwner": bareJid,
                        "eventSid": sid,
                        "eventFrom": from,
                        "activeOwner": activeCall.ownerBareJid,
                        "activeSid": activeCall.sid,
                        "activePeer": activeCall.peer
                    ],
                    nil
                )

                return .just(.clients(.clientSend(
                    bareJid: bareJid,
                    action: .jingle(.declineIncomingBusy)
                )))

            default:
                guard activeCall.status != .finished else {
                    await env.logger.log("call.reducer", .debug, "drop jingle event for terminal call", ["event": "\(event)", "activeSid": activeCall.sid], nil)
                    return .none
                }

                guard jingleEventMatchesActiveCall(event, ownerBareJid: bareJid, activeCall: activeCall) else {
                    await env.logger.log(
                        "call.reducer",
                        .debug,
                        "drop stale jingle event",
                        staleJingleEventLogPayload(event, ownerBareJid: bareJid, activeCall: activeCall),
                        nil
                    )
                    return .none
                }
            }
        } else {
            guard case .incomingProposal = event else {
                await env.logger.log("call.reducer", .debug, "drop jingle event without active call", ["event": "\(event)", "eventOwner": bareJid], nil)
                return .none
            }
        }

        switch event {
        case .incomingRinging:
            return .none

        case .incomingProceed:
            return .just(.call(.outgoing(.prepareOffer)))

        case .incomingAnswer(_, _, let sdpAnswer):
            return .just(.call(.outgoing(.gotAnswer(sdpAnswer))))

        case .remoteIceCandidate(_, _, let sdp, let sdpMid, let sdpMLineIndex):
            return .just(.call(.ice(.gotRemoteIce(sdp, sdpMid, sdpMLineIndex))))

        case .ended(_, _, let reason):
            return .just(.call(.finishing(.jingleEnded(reason: reason))))

        case .incomingProposal(let from, let media, let sid):
            guard let media = Call.Media(rawValue: media.rawValue) else { return .none }
            let callId = callIdFromIncomingSid(sid)
            return .seq([
                .call(.incoming(.start(
                    from: from,
                    media: media,
                    callId: callId,
                    sid: sid,
                    ownerBareJid: bareJid
                ))),
                .call(.incoming(.sendRinging))
            ])

        case .incomingOffer(_, _, let offer):
            guard let call = state.callState.activeCall else { return .none }
            await env.webrtc.setRemoteSdp(.init(kind: .offer, sdp: offer), session: call.session)
            return .none
        }
    }
}

private extension CallReducer {
    static func processVideo(state _: AppState, action: AppAction.CallAction.Video, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .attachLocalRenderer:
            await env.webrtc.tryAttachLocalRenderer()
            return .none

        case .attachRemoteRenderer:
            await env.webrtc.tryAttachRemoteRenderer()
            return .none

        default:
            return .none
        }
    }
}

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

private extension CallReducer {
    static func processFinish(state: AppState, action: AppAction.CallAction.Finishing, env: AppEnvironment) async -> AsyncStream<AppAction> {
        switch action {
        case .endPressed:
            guard let call = state.callState.activeCall else {
                await env.logger.log("call.reducer", .error, "endPressed without active call", nil, nil)
                return .none
            }

            guard call.status != .finished else {
                return await cleanupAfterTerminalState(call)
            }

            if shouldRequestCallKitEnd(call) {
                return await requestCallKitEndIfNeeded(call: call, env: env)
            }

            return await finishLocalEndWithoutCallKit(call: call, env: env)

        case .jingleEnded(let reason):
            guard let call = state.callState.activeCall else {
                return .none
            }

            let finishedCall = call.withTerminalReason(
                resolvedFinishReason(reason, call: call)
            )

            if shouldRequestCallKitEnd(call) {
                return await requestCallKitEndIfNeeded(call: finishedCall, env: env)
            }

            await env.webrtc.stop(session: call.session)
            return await cleanupAfterTerminalState(finishedCall)

        case .webRtcConnectionBroken(let session):
            guard let call = state.callState.activeCall, call.session == session else {
                await env.logger.log("call.reducer", .debug, "drop WebRTC connectionBroken for stale session", ["eventSid": session.sid], nil)
                return .none
            }

            let finishedCall = call.withTerminalReason(
                resolvedFinishReason("err", call: call)
            )

            if shouldRequestCallKitEnd(call) {
                return await requestCallKitEndIfNeeded(call: finishedCall, env: env)
            }

            await env.webrtc.stop(session: call.session)
            return await cleanupAfterTerminalState(finishedCall)

        case .permissionDenied(let session):
            guard let call = state.callState.activeCall, call.session == session else {
                await env.logger.log("call.reducer", .debug, "drop permissionDenied for stale session", ["eventSid": session.sid], nil)
                return .none
            }

            let finishedCall = call.withTerminalReason(.permissionDenied)

            if shouldRequestCallKitEnd(call) {
                return await requestCallKitEndIfNeeded(call: finishedCall, env: env)
            }

            await env.webrtc.stop(session: call.session)
            return await cleanupAfterTerminalState(finishedCall)

        case .callKitEndRequested:
            return .none

        case .callKitEndRequestFailed(let callId, let reason):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .debug, "drop callKit end failure for unknown call", ["callId": "\(callId)"], nil)
                return .none
            }

            await env.logger.log("call.reducer", .error, "callKit end request failed, force cleanup", ["error": reason], nil)
            return await forceCleanupAfterCallKitFailure(call: call, env: env)

        case .callKitProviderReset:
            guard let call = state.callState.activeCall else {
                return .none
            }

            await env.logger.log("call.reducer", .error, "callKit provider reset, force cleanup", nil, nil)
            return await forceCleanupAfterCallKitFailure(call: call, env: env)

        case .callKitActionTimedOut(let callId):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .debug, "drop timed out CallKit action for unknown call", ["callId": "\(callId)"], nil)
                return .none
            }

            await env.logger.log("call.reducer", .error, "callKit action timed out, force cleanup", nil, nil)
            return await forceCleanupAfterCallKitFailure(call: call, env: env)

        case .callKitEnded(let callId):
            guard let call = state.callState.activeCall, call.callId == callId else {
                await env.logger.log("call.reducer", .debug, "drop callKitEnded for unknown call id", ["callId": "\(callId)"], nil)
                return .none
            }

            await env.webrtc.stop(session: call.session)

            if call.finishReason != .none {
                return await cleanupAfterTerminalState(call.withUpdatedStatus(.finished))
            }

            return await finishLocalEndAfterCallKitEnd(call: call, env: env)
        }
    }

    static func shouldRequestCallKitEnd(_ call: Call) -> Bool {
        guard call.isCallKitEndRequested == false else { return false }
        return call.isKnownToCallKit || call.isCallKitStartRequested
    }

    static func finishLocalEndWithoutCallKit(call: Call, env: AppEnvironment) async -> AsyncStream<AppAction> {
        await env.webrtc.stop(session: call.session)
        return await sendProtocolEndIfNeededThenClean(call: call)
    }

    static func finishLocalEndAfterCallKitEnd(call: Call, env: AppEnvironment) async -> AsyncStream<AppAction> {
        await sendProtocolEndLogIfNeeded(call: call, env: env)
        return await sendProtocolEndIfNeededThenClean(call: call)
    }

    static func sendProtocolEndIfNeededThenClean(call: Call) async -> AsyncStream<AppAction> {
        switch call.direction {
        case .incoming:
            if call.terminalDecisionStatus == .ringing {
                return .seq([
                    .call(.incoming(.sendDecline)),
                    .call(.clean)
                ])
            }

            guard shouldSendProtocolEnd(for: call) else {
                return .just(.call(.clean))
            }

            return await hangupThenCleanAfterDelay(call: call)

        case .outgoing:
            guard shouldSendProtocolEnd(for: call) else {
                return .just(.call(.clean))
            }

            return await hangupThenCleanAfterDelay(call: call)
        }
    }

    static func shouldSendProtocolEnd(for call: Call) -> Bool {
        switch call.terminalDecisionStatus {
        case .ringing, .connecting, .connected:
            return true

        case .preparing, .prepared, .reported, .ending, .finished:
            return false
        }
    }

    static func sendProtocolEndLogIfNeeded(call: Call, env: AppEnvironment) async {
        guard shouldSendProtocolEnd(for: call) else {
            await env.logger.log("call.reducer", .debug, "skip protocol end because signaling was not started", ["sid": call.sid, "status": "\(call.terminalDecisionStatus)"], nil)
            return
        }
    }

    static func forceCleanupAfterCallKitFailure(call: Call, env: AppEnvironment) async -> AsyncStream<AppAction> {
        await env.webrtc.stop(session: call.session)

        switch call.direction {
        case .incoming:
            if call.terminalDecisionStatus == .ringing {
                return .seq([
                    .call(.incoming(.sendReject)),
                    .call(.clean)
                ])
            }

        case .outgoing:
            break
        }

        return .seq([
            .clients(.clientSend(bareJid: call.ownerBareJid, action: .jingle(.hangup))),
            .call(.clean)
        ])
    }

    static func cleanupAfterTerminalState(_ call: Call) async -> AsyncStream<AppAction> {
        switch call.finishReason {
        case .ended:
            return cleanAfterDelay()

        case .acceptedElsewhere:
            return .just(.call(.clean))

        case .retracted:
            if call.direction == .outgoing {
                return .none
            }

            return .just(.call(.clean))

        case .connectivityError, .securityError, .permissionDenied, .callKitFailed:
            return .none

        case .busy:
            if call.direction == .outgoing {
                return .none
            }

            return cleanAfterDelay()

        case .none:
            return .just(.call(.clean))
        }
    }

    static func hangupThenCleanAfterDelay(call: Call) async -> AsyncStream<AppAction> {
        AsyncStream { continuation in
            continuation.yield(.clients(.clientSend(
                bareJid: call.ownerBareJid,
                action: .jingle(.hangup)
            )))

            let task = Task {
                _ = try? await Task.sleep(for: .seconds(1))
                continuation.yield(.call(.clean))
                continuation.finish()
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    static func cleanAfterDelay() -> AsyncStream<AppAction> {
        AsyncStream { continuation in
            let task = Task {
                _ = try? await Task.sleep(for: .seconds(1))
                continuation.yield(.call(.clean))
                continuation.finish()
            }

            continuation.onTermination = { @Sendable _ in
                task.cancel()
            }
        }
    }

    static func requestCallKitEndIfNeeded(call: Call, env: AppEnvironment) async -> AsyncStream<AppAction> {
        guard shouldRequestCallKitEnd(call) else { return .none }
        await env.callSystem.endCall(call: call)
        return .just(.call(.finishing(.callKitEndRequested(call.callId))))
    }
}

private extension CallReducer {
    static func resolvedFinishReason(_ reason: String, call: Call) -> Call.FinishReason {
        let normalizedReason = reason
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()

        switch normalizedReason {
        case "", "none":
            return call.terminalDecisionStatus == .connected ? .ended : .connectivityError

        case "success", "ended", "end", "normal", "hangup", "gone":
            return .ended

        case "accepted-elsewhere", "accepted_elsewhere", "acceptedelsewhere":
            return .acceptedElsewhere

        case "busy":
            return .busy

        case "reject", "rejected", "decline", "declined", "cancel", "cancelled":
            if call.direction == .outgoing {
                return .busy
            }

            return .retracted

        case "retract", "retracted":
            return .retracted

        case "security-error", "securityerror", "crypto-error", "cryptoerror", "decryption-failed":
            return .securityError

        case "err", "error", "failed", "failure", "timeout", "unknown", "connectivity-error", "connectivityerror", "failed-transport", "unsupported-transports":
            return .connectivityError

        default:
            return call.terminalDecisionStatus == .connected ? .ended : .connectivityError
        }
    }

    static func reasonFromString(_ reason: String) -> Call.FinishReason {
        switch reason {
        case "success":
            return .ended

        case "retract":
            return .retracted

        case "busy":
            return .busy

        case "cancel":
            return .retracted

        case "security-error":
            return .securityError

        default:
            return .connectivityError
        }
    }

    static func callIdFromIncomingSid(_ sid: String) -> UUID {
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

    static func jingleEventMatchesActiveCall(_ event: another_xmpp_swift.ClientEvent.Jingle, ownerBareJid: String, activeCall: Call) -> Bool {
        guard activeCall.ownerBareJid == ownerBareJid else { return false }
        guard jingleEventDirectionMatchesActiveCall(event, activeCall: activeCall) else { return false }

        switch event {
        case .incomingProposal:
            return false

        case .incomingRinging(let from, let sid):
            return jingleAddressMatchesActiveCall(from: from, sid: sid, activeCall: activeCall)

        case .incomingProceed(let fullJid, let sid, _):
            return jingleAddressMatchesActiveCall(from: fullJid, sid: sid, activeCall: activeCall)

        case .incomingOffer(let from, let sid, _):
            return jingleAddressMatchesActiveCall(from: from, sid: sid, activeCall: activeCall)

        case .incomingAnswer(let from, let sid, _):
            return jingleAddressMatchesActiveCall(from: from, sid: sid, activeCall: activeCall)

        case .remoteIceCandidate(let from, let sid, _, _, _):
            return jingleAddressMatchesActiveCall(from: from, sid: sid, activeCall: activeCall)

        case .ended(let from, let sid, _):
            return jingleAddressMatchesActiveCall(from: from, sid: sid, activeCall: activeCall)
        }
    }

    static func jingleEventDirectionMatchesActiveCall(_ event: another_xmpp_swift.ClientEvent.Jingle, activeCall: Call) -> Bool {
        switch event {
        case .incomingProposal:
            return true

        case .incomingRinging, .incomingProceed, .incomingAnswer:
            return activeCall.direction == .outgoing

        case .incomingOffer:
            return activeCall.direction == .incoming

        case .remoteIceCandidate, .ended:
            return true
        }
    }

    static func jingleAddressMatchesActiveCall(from: String, sid: String, activeCall: Call) -> Bool {
        activeCall.sid == sid && bareJidPart(from) == bareJidPart(activeCall.peer)
    }

    static func bareJidPart(_ jid: String) -> String {
        String(jid.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? Substring(jid))
    }

    static func staleJingleEventLogPayload(_ event: another_xmpp_swift.ClientEvent.Jingle, ownerBareJid: String, activeCall: Call) -> [String: String] {
        var payload = [
            "event": "\(event)",
            "eventOwner": ownerBareJid,
            "activeOwner": activeCall.ownerBareJid,
            "activeSid": activeCall.sid,
            "activePeer": activeCall.peer,
            "activeDirection": "\(activeCall.direction)",
            "activeStatus": "\(activeCall.status)"
        ]

        switch event {
        case .incomingProposal(let from, _, let sid):
            payload["eventFrom"] = from
            payload["eventSid"] = sid

        case .incomingRinging(let from, let sid):
            payload["eventFrom"] = from
            payload["eventSid"] = sid

        case .incomingProceed(let fullJid, let sid, _):
            payload["eventFrom"] = fullJid
            payload["eventSid"] = sid

        case .incomingOffer(let from, let sid, _):
            payload["eventFrom"] = from
            payload["eventSid"] = sid

        case .incomingAnswer(let from, let sid, _):
            payload["eventFrom"] = from
            payload["eventSid"] = sid

        case .remoteIceCandidate(let from, let sid, _, _, _):
            payload["eventFrom"] = from
            payload["eventSid"] = sid

        case .ended(let from, let sid, _):
            payload["eventFrom"] = from
            payload["eventSid"] = sid
        }

        return payload
    }
    // swiftlint:disable:next file_length
}
