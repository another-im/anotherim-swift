import AnotherXMPPC
import CallKit
import Combine
import Foundation

@MainActor
final class CallsModel: ObservableObject {
    private enum OperationKind {
        case start(UUID)
        case respond(UUID)
        case description(UUID)
        case candidate(UUID)
        case end(UUID)
        case media(UUID)

        var callID: UUID {
            switch self {
            case .start(let callID), .respond(let callID), .description(let callID), .candidate(let callID), .end(let callID), .media(let callID):
                callID
            }
        }
    }

    private struct OperationTask {
        let kind: OperationKind
        let task: Task<Void, Never>
    }

    private struct PendingVoIPPush {
        enum Action: Equatable {
            case answer
            case end
        }

        let callID: UUID
        let peer: BareJID
        let isVideo: Bool
        var action: Action?
        var answerActionID: UUID? = nil

        var isEnded: Bool {
            action == .end
        }
    }

    @Published private(set) var activeCall: Call?
    let rendererRegistry: VideoRendererRegistry

    private let runtime: XMPPRuntime
    let logger: AppLogger
    private let callKit: CallKitController
    private let rtc: WebRTCWrapper
    private var runtimeTask: Task<Void, Never>?
    private var callKitTask: Task<Void, Never>?
    private var rtcTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var services: [BareJID: [XMPPCallExternalService]] = [:]
    private var operationTasks: [XMPPOperationID: OperationTask] = [:]
    private var cancelledStartAccounts: [XMPPOperationID: BareJID] = [:]
    private var pendingLocalICE: [UUID: [WebRTCWrapper.ICE]] = [:]
    private var pendingRemoteICE: [UUID: [WebRTCWrapper.ICE]] = [:]
    private var pendingCallKitEndReasons: [UUID: CXCallEndedReason] = [:]
    private var pendingVoIPPushes: [String: PendingVoIPPush] = [:]
    private var pendingVoIPTimeoutTasks: [String: Task<Void, Never>] = [:]
    private var acceptsIncomingCalls = true
    private var allowsCallsFromUnknown = true

    init(runtime: XMPPRuntime, logger: AppLogger, callKit: CallKitController) {
        self.runtime = runtime
        self.logger = logger
        self.callKit = callKit
        let registry = VideoRendererRegistry()
        rendererRegistry = registry
        rtc = WebRTCWrapper(registry: registry)
    }

    deinit {
        runtimeTask?.cancel()
        callKitTask?.cancel()
        rtcTask?.cancel()
        cleanupTask?.cancel()
        for task in pendingVoIPTimeoutTasks.values {
            task.cancel()
        }
        for operation in operationTasks.values {
            operation.task.cancel()
        }
    }

    var activeAccount: BareJID? {
        guard let call = activeCall, !call.isEndingOrFinished else { return nil }
        return call.owner
    }

    var hasLiveCall: Bool {
        if pendingVoIPPushes.values.contains(where: { !$0.isEnded }) { return true }
        guard let call = activeCall else { return false }
        if case .finished = call.phase {
            return false
        }
        return true
    }

    func start() {
        guard runtimeTask == nil else { return }
        runtimeTask = Task { [weak self, runtime] in
            let events = await runtime.events()
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        callKitTask = Task { [weak self, callKit] in
            for await event in callKit.events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        rtcTask = Task { [weak self, rtc] in
            let events = await rtc.events
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
    }

    func stop() async {
        runtimeTask?.cancel()
        runtimeTask = nil
        callKitTask?.cancel()
        callKitTask = nil
        rtcTask?.cancel()
        rtcTask = nil
        cleanupTask?.cancel()
        cleanupTask = nil
        cancelAllOperationTasks()
        cancelledStartAccounts.removeAll()
        pendingLocalICE.removeAll()
        pendingRemoteICE.removeAll()
        pendingCallKitEndReasons.removeAll()
        for task in pendingVoIPTimeoutTasks.values {
            task.cancel()
        }
        pendingVoIPTimeoutTasks.removeAll()
        for pendingPush in pendingVoIPPushes.values {
            if let answerActionID = pendingPush.answerActionID {
                callKit.complete(answerActionID, success: false)
            }
            if !pendingPush.isEnded {
                callKit.reportEnded(callID: pendingPush.callID, reason: .failed)
            }
        }
        pendingVoIPPushes.removeAll()
        if let session = activeCall?.session {
            await rtc.stop(session: session)
        } else {
            await rtc.stop()
        }
        activeCall = nil
    }

    func setForeground(_ foreground: Bool) {
        acceptsIncomingCalls = foreground
    }

    func setCallsFromUnknownEnabled(_ enabled: Bool) {
        allowsCallsFromUnknown = enabled
    }

    func reportIncomingVoIPPush(_ callPush: AppCallPush) async -> Bool {
        if activeCall?.sessionID == callPush.sessionID { return false }
        if pendingVoIPPushes[callPush.sessionID] != nil { return false }
        guard !hasLiveCall else { return false }
        guard let peer = bareJID(callPush.sender) else { return false }

        let pendingPush = PendingVoIPPush(
            callID: UUID(),
            peer: peer,
            isVideo: callPush.media.contains(.video)
        )
        pendingVoIPPushes[callPush.sessionID] = pendingPush
        do {
            try await callKit.reportIncoming(
                callID: pendingPush.callID,
                name: peer.rawValue,
                video: pendingPush.isVideo
            )
            schedulePendingVoIPTimeout(
                proposalID: callPush.sessionID,
                callID: pendingPush.callID
            )
            return true
        } catch {
            pendingVoIPPushes.removeValue(forKey: callPush.sessionID)
            log("incoming push CallKit report failed", callID: pendingPush.callID, error: error)
            return false
        }
    }

    func startOutgoing(owner: BareJID, peer: BareJID, name: String, media: Call.Media) {
        guard owner != peer, !hasLiveCall else { return }
        cleanupTask?.cancel()
        activeCall = Call(
            id: UUID(),
            owner: owner,
            peer: peer,
            name: name,
            direction: .outgoing,
            media: media,
            phase: .preparing,
            isSpeakerEnabled: media == .video,
            isVideoEnabled: media == .video
        )

        Task { [weak self] in
            guard let self, let call = activeCall else { return }
            let permission = await CallPermissions.check(video: call.isVideo)
            guard
                var current = activeCall,
                current.id == call.id,
                !current.isEndingOrFinished else { return }
            guard permission.granted else {
                await finish(callID: call.id, reason: .permissionDenied, reportCallKit: false)
                return
            }
            current.isCallKitStartRequested = true
            activeCall = current
            callKit.requestStart(current)
        }
    }

    func requestAnswer() {
        guard let call = activeCall, call.isIncomingRinging, call.isKnownToCallKit else { return }
        callKit.requestAnswer(call)
    }

    func requestEnd() {
        guard var call = activeCall, !call.isCallKitEndRequested else { return }
        call.isCallKitEndRequested = true
        call.localFailureReason = nil
        call.phase = .ending
        activeCall = call
        if let session = call.session {
            Task { [rtc] in
                await rtc.stop(session: session)
            }
        }
        if call.isKnownToCallKit {
            callKit.requestEnd(call)
        } else if call.isCallKitStartRequested || call.startOperationID != nil {
            call.cancelBeforeSession = true
            activeCall = call
            Task { [weak self] in
                await self?.endWithoutCallKit(callID: call.id)
            }
        } else {
            Task { [weak self] in
                await self?.finish(callID: call.id, reason: .cancelled, reportCallKit: false)
            }
        }
    }

    func toggleMute() {
        guard var call = activeCall else { return }
        guard call.session != nil else {
            call.isMuted.toggle()
            activeCall = call
            return
        }
        callKit.requestMute(call, muted: !call.isMuted)
    }

    func toggleSpeaker() {
        guard var call = activeCall else { return }
        guard call.session != nil else {
            call.isSpeakerEnabled.toggle()
            activeCall = call
            return
        }
        Task {
            await rtc.setSpeaker(!call.isSpeakerEnabled)
        }
    }

    func toggleVideo() {
        guard var call = activeCall, call.isVideo else { return }
        call.isVideoEnabled.toggle()
        activeCall = call
        guard call.session != nil else { return }
        Task {
            await rtc.setVideo(call.isVideoEnabled)
        }
    }

    func switchCamera() {
        guard let call = activeCall, call.isVideo, call.isVideoEnabled else { return }
        Task {
            await rtc.switchCamera()
        }
    }

    func retry() {
        guard
            let call = activeCall,
            case .finished(let reason) = call.phase,
            reason.permitsRetry,
            call.direction == .outgoing else { return }
        activeCall = nil
        startOutgoing(owner: call.owner, peer: call.peer, name: call.name, media: call.media)
    }

    func closeFinished() {
        guard let call = activeCall, case .finished = call.phase else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        activeCall = nil
    }

    func terminateActiveCall() async {
        guard var call = activeCall else { return }
        cleanupTask?.cancel()
        cleanupTask = nil
        call.phase = .ending
        call.finishedAt = Date()
        activeCall = call
        await rtc.stop(session: call.session)
        if let sessionID = call.sessionID {
            _ = try? await runtime.endCall(sessionID: sessionID, reason: call.connectedAt == nil ? .cancel : .success, account: call.owner)
        }
        if call.isKnownToCallKit {
            callKit.reportEnded(call, reason: .failed)
        }
        if let operationID = call.startOperationID, call.sessionID == nil {
            cancelledStartAccounts[operationID] = call.owner
        }
        cancelOperationTasks(for: call.id)
        pendingLocalICE.removeAll()
        pendingRemoteICE.removeAll()
        pendingCallKitEndReasons.removeAll()
        activeCall = nil
    }
}

extension CallsModel {
    nonisolated static func externalServicesSession(
        _ event: XMPPCallEvent,
        account: BareJID,
        activeCall: Call?
    ) -> CallSessionIdentity? {
        guard
            let call = activeCall,
            !call.isEndingOrFinished,
            call.owner == account,
            let session = call.session,
            event.sessionID == session.sessionID
        else { return nil }
        return session
    }
}

private extension CallsModel {
    func cancelAllOperationTasks() {
        let tasks = operationTasks.values.map(\.task)
        operationTasks.removeAll()
        for task in tasks {
            task.cancel()
        }
    }

    func cancelOperationTasks(for callID: UUID) {
        let operationIDs = operationTasks.compactMap { operationID, operation -> XMPPOperationID? in
            guard operation.kind.callID == callID else { return nil }
            guard cancelledStartAccounts[operationID] == nil else { return nil }
            return operationID
        }
        for operationID in operationIDs {
            operationTasks.removeValue(forKey: operationID)?.task.cancel()
        }
    }

    func handle(_ event: XMPPEvent) async {
        guard let account = event.account else { return }

        switch event.kind {
        case .call(let callEvent):
            await handle(callEvent, account: account)

        case .disconnected:
            handleSignalingInterruption(account: account)

        case .sessionReady:
            guard let call = activeCall, call.owner == account, call.needsOutgoingSignalingStart else { return }
            await startOutgoingSignalingIfPossible(callID: call.id)

        case .saslFailed:
            guard let call = activeCall, call.owner == account, !call.isEndingOrFinished else { return }
            await finish(callID: call.id, reason: .accountUnavailable, reportCallKit: true)

        default:
            break
        }
    }

    func handle(_ event: XMPPCallEvent, account: BareJID) async {
        if event.kind == .externalServices {
            let usableServices = event.services.filter(\.isUsable)
            services[account] = usableServices
            guard let session = Self.externalServicesSession(event, account: account, activeCall: activeCall) else {
                return
            }
            if await rtc.updateICEServers(session: session, services: usableServices) == false {
                log("WebRTC ICE server update failed", owner: account, sessionID: session.sessionID)
            }
            return
        }
        switch event.kind {
        case .stateChanged:
            await handleState(event, account: account)

        case .remoteDescription:
            await handleRemoteDescription(event, account: account)

        case .remoteCandidate:
            guard
                let call = matchingCall(event, account: account),
                !call.isEndingOrFinished,
                let session = call.session,
                let candidate = event.candidate
            else { return }
            let ice = WebRTCWrapper.ICE(
                sdp: candidate,
                mid: event.mid,
                index: event.mLineIndex
            )
            if call.shouldDeferRemoteMedia {
                pendingRemoteICE[call.id, default: []].append(ice)
                return
            }
            await ensureWebRTCStarted(callID: call.id)
            await rtc.addRemoteICE(session: session, ice: ice)

        case .externalServices, .unknown:
            break
        }
    }

    func handleState(_ event: XMPPCallEvent, account: BareJID) async {
        if event.state == .incomingProposed {
            await handleIncoming(event, account: account, origin: .jmi)
            return
        }
        if
            event.state == .outgoingProposed,
            let sessionID = event.sessionID,
            Self.shouldCancelRestoredOutgoingProposal(
                account: account,
                sessionID: sessionID,
                activeCall: activeCall
            )
        {
            do {
                _ = try await runtime.endCall(sessionID: sessionID, reason: .cancel, account: account)
            } catch {
                log("restored outgoing call cleanup failed", owner: account, sessionID: sessionID, error: error)
            }
            return
        }

        guard var call = matchingCall(event, account: account) else { return }
        guard call.acceptsSignalingEvent(event.state) else { return }
        if Self.isAnsweredElsewhere(event, call: call) {
            call.signalingState = event.state
            activeCall = call
            await finish(callID: call.id, reason: .answeredElsewhere, reportCallKit: true)
            return
        }

        call.signalingState = event.state
        call.mediaState = event.mediaState
        switch event.state {
        case .ringing:
            call.phase = .ringing

        case .proceeded:
            call.phase = .connecting

        case .negotiating, .signalingEstablished:
            if call.phase != .connected {
                call.phase = .connecting
            }

        case .terminating:
            call.phase = .ending

        case .ended:
            activeCall = call
            let terminalReason = call.localFailureReason ?? finishReason(event.reason)
            await finish(callID: call.id, reason: terminalReason, reportCallKit: !call.isCallKitEndRequested)
            return

        case .none, .outgoingProposed, .incomingProposed, .unknown:
            break
        }
        activeCall = call

        if event.state == .proceeded {
            await ensureWebRTCStarted(callID: call.id)
            guard
                var current = activeCall,
                current.id == call.id,
                current.direction == .outgoing,
                !current.isInitialOfferRequested,
                let session = current.session
            else { return }
            current.isInitialOfferRequested = true
            activeCall = current
            await rtc.makeOffer(session: session)
        }
    }

    // swiftlint:disable:next function_body_length
    func handleIncoming(_ event: XMPPCallEvent, account: BareJID, origin: Call.SignalingOrigin, remoteDescription: Call.RemoteDescription? = nil) async {
        guard
            let sessionID = event.sessionID,
            let peerRaw = event.peerJID,
            let peer = bareJID(peerRaw) else { return }

        let pendingPush = origin == .jmi ? pendingVoIPPushes.removeValue(forKey: sessionID) : nil
        #if DEBUG
            if origin == .jmi {
                AppPushDiagnosticsStore.recordVoIPJMI(
                    "received propose=\(sessionID) matched=\(pendingPush != nil)"
                )
            }
        #endif
        if pendingPush != nil {
            pendingVoIPTimeoutTasks.removeValue(forKey: sessionID)?.cancel()
        }
        if let pendingPush, pendingPush.peer != peer {
            rejectPendingVoIPPush(pendingPush, reason: .failed)
            log(
                "incoming push peer mismatch",
                sessionID: sessionID,
                callID: pendingPush.callID,
                message: "\(pendingPush.peer.rawValue) != \(peer.rawValue)"
            )
            _ = try? await runtime.respondToCall(AXC_CALL_RESPONSE_REJECT, sessionID: sessionID, account: account)
            return
        }
        if let pendingPush, pendingPush.isEnded {
            rejectPendingVoIPPush(pendingPush, reason: .failed)
            _ = try? await runtime.respondToCall(
                AXC_CALL_RESPONSE_REJECT,
                sessionID: sessionID,
                account: account
            )
            return
        }
        let wasReportedByPush = pendingPush != nil

        if !allowsCallsFromUnknown {
            let isKnown = await isKnownContact(peer, account: account)
            if !allowsCallsFromUnknown, !isKnown {
                do {
                    if origin == .jmi {
                        _ = try await runtime.respondToCall(
                            AXC_CALL_RESPONSE_REJECT,
                            sessionID: sessionID,
                            account: account
                        )
                    } else {
                        _ = try await runtime.endCall(sessionID: sessionID, reason: .decline, account: account)
                    }
                } catch {
                    log(
                        "unknown caller rejection failed",
                        owner: account,
                        sessionID: sessionID,
                        error: error
                    )
                }
                rejectPendingVoIPPush(pendingPush, reason: .unanswered)
                return
            }
        }

        if (!acceptsIncomingCalls && !wasReportedByPush) || hasLiveCall {
            do {
                _ = try await runtime.endCall(sessionID: sessionID, reason: .busy, account: account)
            } catch {
                log("busy rejection failed", owner: account, sessionID: sessionID, error: error)
            }
            rejectPendingVoIPPush(pendingPush, reason: .unanswered)
            return
        }

        cleanupTask?.cancel()
        let name = await contactName(peer, account: account)
        if (!acceptsIncomingCalls && !wasReportedByPush) || hasLiveCall {
            do {
                _ = try await runtime.endCall(sessionID: sessionID, reason: .busy, account: account)
            } catch {
                log("busy rejection failed", owner: account, sessionID: sessionID, error: error)
            }
            rejectPendingVoIPPush(pendingPush, reason: .unanswered)
            return
        }
        var call = Call(
            id: pendingPush?.callID ?? UUID(),
            sessionID: sessionID,
            owner: account,
            peer: peer,
            name: name,
            direction: .incoming,
            media: event.media.contains(.video) ? .video : .audio,
            phase: .ringing,
            signalingOrigin: origin,
            pendingRemoteDescription: remoteDescription,
            signalingState: origin == .jmi ? .incomingProposed : event.state,
            isSpeakerEnabled: event.media.contains(.video),
            isVideoEnabled: event.media.contains(.video)
        )
        activeCall = call

        if wasReportedByPush {
            call.isKnownToCallKit = true
            activeCall = call
            callKit.updateIncoming(call)
        } else {
            do {
                try await callKit.reportIncoming(call)
            } catch {
                if pendingCallKitEndReasons.removeValue(forKey: call.id) != nil {
                    return
                }
                log("incoming CallKit report failed", owner: account, sessionID: sessionID, error: error)
                if origin == .jmi {
                    _ = try? await runtime.respondToCall(
                        AXC_CALL_RESPONSE_REJECT,
                        sessionID: sessionID,
                        account: account
                    )
                } else {
                    _ = try? await runtime.endCall(
                        sessionID: sessionID,
                        reason: .failedApplication,
                        account: account
                    )
                }
                await finish(callID: call.id, reason: .callKitFailed, reportCallKit: false)
                return
            }

            if let reason = pendingCallKitEndReasons.removeValue(forKey: call.id) {
                call.finishedAt = Date()
                callKit.reportEnded(call, reason: reason)
                return
            }
            guard activeCall?.id == call.id else {
                call.finishedAt = Date()
                callKit.reportEnded(call, reason: .remoteEnded)
                return
            }
            call.isKnownToCallKit = true
            activeCall = call
        }
        guard origin == .jmi else { return }
        if pendingPush?.action == .answer {
            await answerCallKitAction(call.id, actionID: pendingPush?.answerActionID)
            return
        }
        do {
            let operation = try await runtime.respondToCall(AXC_CALL_RESPONSE_RINGING, sessionID: sessionID, account: account)
            track(operation, as: .respond(call.id), account: account)
        } catch {
            log("incoming ringing failed", owner: account, sessionID: sessionID, error: error)
            await finish(
                callID: call.id,
                reason: finishReason(error, fallback: .applicationError),
                reportCallKit: true
            )
        }
    }

    func handleRemoteDescription(_ event: XMPPCallEvent, account: BareJID) async {
        guard let sdp = event.sdp, event.descriptionType != .unknown else { return }
        guard let call = matchingCall(event, account: account) else {
            guard event.descriptionType == .offer else { return }
            await handleIncoming(
                event,
                account: account,
                origin: .directJingle,
                remoteDescription: Call.RemoteDescription(type: .offer, sdp: sdp)
            )
            return
        }
        guard !call.isEndingOrFinished, let session = call.session else { return }
        if call.shouldDeferRemoteMedia {
            var updated = call
            updated.pendingRemoteDescription = Call.RemoteDescription(type: event.descriptionType, sdp: sdp)
            activeCall = updated
            return
        }
        guard call.direction == .outgoing || call.isAnswered else { return }
        await ensureWebRTCStarted(callID: call.id)
        await rtc.applyRemoteDescription(session: session, type: event.descriptionType, sdp: sdp)
    }
}

private extension CallsModel {
    func handle(_ event: CallKitController.Event) async {
        switch event {
        case .action(let kind, let callID, let actionID):
            switch kind {
            case .start:
                await startCallKitAction(callID, actionID: actionID)

            case .answer:
                if !handlePendingVoIPAction(.answer, callID: callID, actionID: actionID) {
                    await answerCallKitAction(callID, actionID: actionID)
                }

            case .end:
                if !handlePendingVoIPAction(.end, callID: callID, actionID: actionID) {
                    await endCallKitAction(callID, actionID: actionID)
                }

            case .mute:
                break
            }

        case .mute(let callID, let actionID, let muted):
            await muteCallKitAction(callID, actionID: actionID, muted: muted)

        case .transactionFailed(let kind, let callID, let message):
            guard activeCall?.id == callID else { return }
            log("CallKit transaction failed", callID: callID, message: message)
            guard kind != .mute else { return }
            await failCallKit(callID: callID)

        case .actionTimedOut(let kind, let callID):
            if
                kind == .answer,
                let proposalID = pendingVoIPPushes.first(where: { $0.value.callID == callID })?.key
            {
                pendingVoIPTimeoutTasks.removeValue(forKey: proposalID)?.cancel()
                expirePendingVoIPPush(proposalID: proposalID, callID: callID)
                return
            }
            guard activeCall?.id == callID else { return }
            log("CallKit action timed out", callID: callID, message: String(describing: kind))
            guard kind != .mute else { return }
            await failCallKit(callID: callID)

        case .audioSession(let enabled):
            await rtc.configureAudioSession(enabled: enabled)
            if enabled, let call = activeCall {
                await rtc.setMuted(call.isMuted)
                await rtc.setSpeaker(call.isSpeakerEnabled)
            }

        case .reset:
            if let call = activeCall {
                await rtc.stop(session: call.session)
                if call.direction == .outgoing, call.sessionID == nil, let operationID = call.startOperationID {
                    cancelledStartAccounts[operationID] = call.owner
                }
                if let sessionID = call.sessionID {
                    _ = try? await runtime.endCall(sessionID: sessionID, reason: .generalError, account: call.owner)
                }
                cancelOperationTasks(for: call.id)
            } else {
                cancelAllOperationTasks()
            }
            pendingLocalICE.removeAll()
            pendingRemoteICE.removeAll()
            pendingCallKitEndReasons.removeAll()
            for task in pendingVoIPTimeoutTasks.values {
                task.cancel()
            }
            pendingVoIPTimeoutTasks.removeAll()
            pendingVoIPPushes.removeAll()
            activeCall = nil
        }
    }

    func schedulePendingVoIPTimeout(proposalID: String, callID: UUID) {
        pendingVoIPTimeoutTasks[proposalID]?.cancel()
        pendingVoIPTimeoutTasks[proposalID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.expirePendingVoIPPush(proposalID: proposalID, callID: callID)
        }
    }

    func expirePendingVoIPPush(proposalID: String, callID: UUID) {
        pendingVoIPTimeoutTasks.removeValue(forKey: proposalID)
        guard
            var pendingPush = pendingVoIPPushes[proposalID],
            pendingPush.callID == callID
        else { return }

        if !pendingPush.isEnded {
            if let answerActionID = pendingPush.answerActionID {
                callKit.complete(answerActionID, success: false)
                pendingPush.answerActionID = nil
            }
            let reason: CXCallEndedReason = pendingPush.action == .answer ? .failed : .unanswered
            callKit.reportEnded(callID: callID, reason: reason)
            log("incoming push timed out waiting for JMI", sessionID: proposalID, callID: callID)
            pendingPush.action = .end
            pendingVoIPPushes[proposalID] = pendingPush
        }

        pendingVoIPTimeoutTasks[proposalID] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(90))
            guard !Task.isCancelled else { return }
            self?.removePendingVoIPPushTombstone(proposalID: proposalID, callID: callID)
        }
    }

    func removePendingVoIPPushTombstone(proposalID: String, callID: UUID) {
        pendingVoIPTimeoutTasks.removeValue(forKey: proposalID)
        guard pendingVoIPPushes[proposalID]?.callID == callID else { return }
        pendingVoIPPushes.removeValue(forKey: proposalID)
    }

    private func handlePendingVoIPAction(_ action: PendingVoIPPush.Action, callID: UUID, actionID: UUID) -> Bool {
        guard
            let proposalID = pendingVoIPPushes.first(where: { $0.value.callID == callID })?.key,
            var pendingPush = pendingVoIPPushes[proposalID]
        else { return false }

        switch action {
        case .answer:
            guard !pendingPush.isEnded else {
                callKit.complete(actionID, success: false)
                return true
            }
            if let previousActionID = pendingPush.answerActionID, previousActionID != actionID {
                callKit.complete(previousActionID, success: false)
            }
            pendingPush.action = .answer
            pendingPush.answerActionID = actionID

        case .end:
            if let answerActionID = pendingPush.answerActionID {
                callKit.complete(answerActionID, success: false)
            }
            pendingPush.action = .end
            pendingPush.answerActionID = nil
            callKit.complete(actionID, success: true)
        }
        pendingVoIPPushes[proposalID] = pendingPush
        return true
    }

    private func rejectPendingVoIPPush(_ pendingPush: PendingVoIPPush?, reason: CXCallEndedReason) {
        guard let pendingPush else { return }
        if let answerActionID = pendingPush.answerActionID {
            callKit.complete(answerActionID, success: false)
        }
        if !pendingPush.isEnded {
            callKit.reportEnded(callID: pendingPush.callID, reason: reason)
        }
    }

    func completeCallKitAction(_ actionID: UUID?, success: Bool) {
        guard let actionID else { return }
        callKit.complete(actionID, success: success)
    }

    func failCallKit(callID: UUID) async {
        guard let call = activeCall, call.id == callID else { return }
        if let sessionID = call.sessionID {
            do {
                if call.direction == .incoming, call.signalingState == .incomingProposed || call.signalingState == .ringing {
                    _ = try await runtime.respondToCall(AXC_CALL_RESPONSE_REJECT, sessionID: sessionID, account: call.owner)
                } else {
                    _ = try await runtime.endCall(sessionID: sessionID, reason: .generalError, account: call.owner)
                }
            } catch {
                log("CallKit failure cleanup failed", owner: call.owner, callID: callID, error: error)
            }
        }
        await finish(callID: callID, reason: .callKitFailed, reportCallKit: true)
    }

    func startCallKitAction(_ callID: UUID, actionID: UUID) async {
        guard var call = activeCall, call.id == callID, call.direction == .outgoing else {
            callKit.complete(actionID, success: false)
            return
        }
        guard !call.isCallKitEndRequested else {
            callKit.complete(actionID, success: false)
            await finish(callID: callID, reason: .cancelled, reportCallKit: false)
            return
        }

        call.isKnownToCallKit = true
        call.phase = .calling
        activeCall = call
        callKit.complete(actionID, success: true)
        await startOutgoingSignalingIfPossible(callID: callID)
    }

    func startOutgoingSignalingIfPossible(callID: UUID) async {
        guard let call = activeCall, call.id == callID, call.needsOutgoingSignalingStart else { return }

        do {
            guard
                let operation = try await runtime.startCall(
                    to: call.peer,
                    media: call.media.xmpp,
                    account: call.owner
                ) else { return }
            guard var current = activeCall, current.id == callID, current.needsOutgoingSignalingStart else {
                cancelledStartAccounts[operation] = call.owner
                track(operation, as: .start(callID), account: call.owner)
                return
            }
            current.startOperationID = operation
            activeCall = current
            track(operation, as: .start(callID), account: call.owner)
        } catch {
            guard let current = activeCall, current.id == callID, !current.isEndingOrFinished else { return }
            if Self.shouldRetryOutgoingStart(error) {
                log("outgoing call start deferred", owner: call.owner, callID: callID, error: error)
                return
            }
            log("outgoing call start failed", owner: call.owner, callID: callID, error: error)
            await finish(
                callID: callID,
                reason: Self.outgoingStartFailureReason(error),
                reportCallKit: true
            )
        }
    }

    func answerCallKitAction(_ callID: UUID, actionID: UUID?) async {
        guard
            let call = activeCall,
            call.id == callID,
            call.direction == .incoming,
            let sessionID = call.sessionID
        else {
            completeCallKitAction(actionID, success: false)
            return
        }

        let permission = await CallPermissions.check(video: call.isVideo)
        guard
            var current = activeCall,
            current.id == callID,
            !current.isEndingOrFinished
        else {
            completeCallKitAction(actionID, success: false)
            return
        }
        guard permission.granted else {
            completeCallKitAction(actionID, success: false)
            if current.requiresJMIProceed {
                _ = try? await runtime.respondToCall(
                    AXC_CALL_RESPONSE_REJECT,
                    sessionID: sessionID,
                    account: current.owner
                )
            } else {
                _ = try? await runtime.endCall(sessionID: sessionID, reason: .decline, account: current.owner)
            }
            await finish(callID: callID, reason: .permissionDenied, reportCallKit: true)
            return
        }

        current.isAnswered = true
        current.phase = .connecting
        activeCall = current

        if !current.requiresJMIProceed {
            await ensureWebRTCStarted(callID: callID)
            guard
                var latest = activeCall,
                latest.id == callID,
                !latest.isEndingOrFinished
            else {
                completeCallKitAction(actionID, success: false)
                return
            }
            guard let session = latest.session, let description = latest.pendingRemoteDescription else {
                completeCallKitAction(actionID, success: false)
                await finish(callID: callID, reason: .applicationError, reportCallKit: true)
                return
            }
            latest.pendingRemoteDescription = nil
            activeCall = latest
            let candidates = pendingRemoteICE.removeValue(forKey: callID) ?? []
            await rtc.applyRemoteDescription(session: session, type: description.type, sdp: description.sdp)
            for candidate in candidates {
                await rtc.addRemoteICE(session: session, ice: candidate)
            }
            completeCallKitAction(actionID, success: true)
            return
        }

        do {
            let operation = try await runtime.respondToCall(AXC_CALL_RESPONSE_PROCEED, sessionID: sessionID, account: current.owner)
            guard
                let latest = activeCall,
                latest.id == callID,
                !latest.isEndingOrFinished
            else {
                completeCallKitAction(actionID, success: false)
                return
            }
            current = latest
            track(operation, as: .respond(callID), account: current.owner)
            activeCall = current
            completeCallKitAction(actionID, success: true)
            await ensureWebRTCStarted(callID: callID)
        } catch {
            completeCallKitAction(actionID, success: false)
            log("incoming call answer failed", owner: call.owner, callID: callID, error: error)
            await finish(
                callID: callID,
                reason: finishReason(error, fallback: .applicationError),
                reportCallKit: true
            )
        }
    }

    func muteCallKitAction(_ callID: UUID, actionID: UUID, muted: Bool) async {
        guard var call = activeCall, call.id == callID, call.session != nil else {
            callKit.complete(actionID, success: false)
            return
        }
        call.isMuted = muted
        activeCall = call
        await rtc.setMuted(muted)
        callKit.complete(actionID, success: true)
    }

    func endCallKitAction(_ callID: UUID, actionID: UUID) async {
        guard var call = activeCall, call.id == callID else {
            callKit.complete(actionID, success: false)
            return
        }
        if case .finished = call.phase {
            callKit.complete(actionID, success: true)
            return
        }
        call.phase = .ending
        call.isCallKitEndRequested = true
        call.localFailureReason = nil
        activeCall = call
        await rtc.stop(session: call.session)

        guard var current = activeCall, current.id == callID else {
            callKit.complete(actionID, success: true)
            return
        }
        if case .finished = current.phase {
            callKit.complete(actionID, success: true)
            return
        }
        call = current
        callKit.complete(actionID, success: true)

        guard let sessionID = call.sessionID else {
            if call.startOperationID != nil {
                call.cancelBeforeSession = true
                activeCall = call
            } else {
                await finish(callID: callID, reason: .cancelled, reportCallKit: false)
            }
            return
        }

        do {
            let operation: XMPPOperationID
            if call.direction == .incoming, call.signalingState == .incomingProposed || call.signalingState == .ringing {
                operation = try await runtime.respondToCall(AXC_CALL_RESPONSE_REJECT, sessionID: sessionID, account: call.owner)
            } else {
                operation = try await runtime.endCall(
                    sessionID: sessionID,
                    reason: call.connectedAt == nil ? .cancel : .success,
                    account: call.owner
                )
            }
            track(operation, as: .end(callID), account: call.owner)
        } catch {
            log("call end failed", owner: call.owner, callID: callID, error: error)
            await finish(
                callID: callID,
                reason: call.connectedAt == nil ? .cancelled : .ended,
                reportCallKit: false
            )
        }
    }

    func endWithoutCallKit(callID: UUID) async {
        guard let call = activeCall, call.id == callID else { return }
        if
            call.direction == .incoming,
            call.signalingState == .incomingProposed || call.signalingState == .ringing,
            let sessionID = call.sessionID
        // swiftlint:disable:next opening_brace
        {
            _ = try? await runtime.respondToCall(AXC_CALL_RESPONSE_REJECT, sessionID: sessionID, account: call.owner)
            await finish(callID: callID, reason: .cancelled, reportCallKit: false)
        } else if call.sessionID != nil {
            await sendEnd(callID: callID, reason: .cancel)
        }
    }
}

private extension CallsModel {
    func handle(_ event: WebRTCWrapper.Event) async {
        switch event {
        case .localDescription(let session, let type, let sdp):
            guard
                var call = matchingCall(session),
                !call.isEndingOrFinished,
                !call.isLocalDescriptionPending,
                !call.isLocalDescriptionSubmitted
            else { return }
            call.isLocalDescriptionPending = true
            activeCall = call
            do {
                let operation = try await runtime.setCallLocalDescription(
                    sdp,
                    type: type,
                    sessionID: session.sessionID,
                    account: call.owner
                )
                track(operation, as: .description(call.id), account: call.owner)
            } catch {
                log("local SDP submission failed", owner: call.owner, callID: call.id, error: error)
                await finish(
                    callID: call.id,
                    reason: finishReason(error, fallback: .applicationError),
                    reportCallKit: true
                )
            }

        case .localICE(let session, let ice):
            guard let call = matchingCall(session), !call.isEndingOrFinished else { return }
            guard call.isLocalDescriptionSubmitted else {
                pendingLocalICE[call.id, default: []].append(ice)
                return
            }
            await sendLocalICE(ice, session: session)

        case .mediaState(let session, let state):
            guard var call = matchingCall(session), !call.isEndingOrFinished else { return }
            call.mediaState = state
            switch state {
            case .checking:
                if call.phase != .connected {
                    call.phase = .connecting
                }

            case .connected:
                call.phase = .connected
                if call.connectedAt == nil {
                    call.connectedAt = Date()
                    callKit.reportConnected(call)
                }

            case .disconnected:
                call.phase = .reconnecting

            case .failed:
                call.phase = .ending
                call.localFailureReason = .connectivityError

            case .new, .closed, .unknown:
                break
            }
            activeCall = call
            if state == .failed {
                await rtc.stop(session: session)
                guard let current = activeCall, current.id == call.id else { return }
                if case .finished = current.phase { return }
            }
            do {
                let operation = try await runtime.reportCallMediaState(
                    state,
                    sessionID: session.sessionID,
                    account: call.owner
                )
                track(operation, as: .media(call.id), account: call.owner)
            } catch {
                log("media state report failed", owner: call.owner, callID: call.id, error: error)
            }

        case .failed(let session, let message):
            guard let call = matchingCall(session), !call.isEndingOrFinished else { return }
            log("WebRTC failure", owner: call.owner, callID: call.id, message: message)
            await failMedia(call, reason: .connectivityError)

        case .localVideo(let session, let available):
            update(session) {
                $0.isLocalVideoAvailable = available
                $0.isVideoEnabled = available
            }

        case .remoteVideo(let session, let available):
            update(session) { $0.isRemoteVideoAvailable = available }

        case .muted(let session, let muted):
            update(session) { $0.isMuted = muted }

        case .speaker(let session, let enabled):
            update(session) { $0.isSpeakerEnabled = enabled }
        }
    }

    private func track(_ operationID: XMPPOperationID, as operation: OperationKind, account: BareJID) {
        operationTasks[operationID]?.task.cancel()
        let task = Task { [weak self, runtime] in
            do {
                guard let clientID = await runtime.clientID(for: account) else {
                    throw XMPPError.from(code: AXC_STATUS_NOT_FOUND)
                }
                let result = try await runtime.waitForCompletion(operationID, clientID: clientID)
                guard !Task.isCancelled else { return }
                await self?.complete(operationID, operation: operation, result: result, error: nil)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                await self?.complete(operationID, operation: operation, result: nil, error: error)
            }
        }
        operationTasks[operationID] = OperationTask(kind: operation, task: task)
    }

    private func complete(
        _ operationID: XMPPOperationID,
        operation: OperationKind,
        result: XMPPActionResult?,
        error: (any Error)?
    ) async {
        operationTasks.removeValue(forKey: operationID)
        if let owner = cancelledStartAccounts.removeValue(forKey: operationID) {
            guard error == nil, let sessionID = result?.sessionID else { return }
            _ = try? await runtime.endCall(sessionID: sessionID, reason: .cancel, account: owner)
            return
        }
        guard let call = activeCall, call.id == operation.callID else { return }

        guard let error else {
            if case .start = operation {
                guard call.startOperationID == operationID else { return }
                guard let result else { return }
                var updated = call
                guard Self.bindStartSession(operationID: operationID, result: result, call: &updated) else {
                    await finish(callID: call.id, reason: .applicationError, reportCallKit: true)
                    return
                }
                activeCall = updated
                if updated.cancelBeforeSession {
                    await sendEnd(callID: updated.id, reason: .cancel)
                    return
                }
                if updated.isVideo {
                    await ensureWebRTCStarted(callID: updated.id)
                }
                return
            }
            if case .description = operation {
                var updated = call
                updated.isLocalDescriptionPending = false
                updated.isLocalDescriptionSubmitted = true
                activeCall = updated
                let candidates = pendingLocalICE.removeValue(forKey: call.id) ?? []
                guard let session = updated.session else { return }
                for candidate in candidates {
                    await sendLocalICE(candidate, session: session)
                }
            }
            return
        }

        if isTransient(error) {
            switch operation {
            case .media, .candidate:
                log(
                    "call action interrupted by reconnect",
                    owner: call.owner,
                    callID: call.id,
                    error: error
                )
                return

            case .start:
                var updated = call
                updated.startOperationID = nil
                updated.phase = .reconnecting
                activeCall = updated
                log(
                    "outgoing call start interrupted by reconnect",
                    owner: call.owner,
                    callID: call.id,
                    error: error
                )
                return

            case .respond, .description:
                log(
                    "call signaling interrupted by reconnect",
                    owner: call.owner,
                    callID: call.id,
                    error: error
                )
                await finish(callID: call.id, reason: .accountUnavailable, reportCallKit: true)
                return

            case .end:
                break
            }
        }

        switch operation {
        case .start:
            var updated = call
            updated.startOperationID = nil
            activeCall = updated
            if Self.shouldRetryOutgoingStart(error) {
                updated.phase = .reconnecting
                activeCall = updated
                return
            }
            await finish(
                callID: call.id,
                reason: Self.outgoingStartFailureReason(error),
                reportCallKit: true
            )

        case .description, .respond, .media:
            await finish(
                callID: call.id,
                reason: finishReason(error, fallback: .applicationError),
                reportCallKit: true
            )

        case .candidate:
            log("call action failed", owner: call.owner, callID: call.id, error: error)

        case .end:
            log("call end action failed", owner: call.owner, callID: call.id, error: error)
            let reason: Call.FinishReason = call.connectedAt == nil ? .cancelled : .ended
            await finish(callID: call.id, reason: reason, reportCallKit: false)
        }
    }

    func handleSignalingInterruption(account: BareJID) {
        guard var call = activeCall, call.owner == account, !call.isEndingOrFinished else { return }
        guard call.mediaState != .connected else { return }
        call.phase = .reconnecting
        activeCall = call
    }

    func isTransient(_ error: any Error) -> Bool {
        (error as? XMPPError)?.code == Int32(AXC_STATUS_INTERRUPTED.rawValue)
    }

    func finishReason(
        _ error: any Error,
        fallback: Call.FinishReason
    ) -> Call.FinishReason {
        guard let error = error as? XMPPError else {
            return fallback
        }
        let detail = error.serverText?.lowercased() ?? ""
        guard
            error.code == Int32(AXC_STATUS_CONSTRAINT.rawValue),
            detail.contains("trust") || detail.contains("identity")
        else {
            return fallback
        }
        return .identityUntrusted
    }

    func sendLocalICE(_ ice: WebRTCWrapper.ICE, session: CallSessionIdentity) async {
        guard let call = matchingCall(session), !call.isEndingOrFinished else { return }
        do {
            let operation = try await runtime.addCallICECandidate(
                ice.sdp,
                mid: ice.mid,
                mLineIndex: ice.index,
                sessionID: session.sessionID,
                account: call.owner
            )
            track(operation, as: .candidate(call.id), account: call.owner)
        } catch {
            log("local ICE submission failed", owner: call.owner, callID: call.id, error: error)
        }
    }

    func ensureWebRTCStarted(callID: UUID) async {
        guard var call = activeCall, call.id == callID, !call.isWebRTCStarted, let session = call.session else { return }
        call.isWebRTCStarted = true
        activeCall = call
        await rtc.start(session: session, video: call.isVideo, services: services[call.owner] ?? [])
        if await rtc.updateICEServers(session: session, services: services[call.owner] ?? []) == false {
            log("WebRTC ICE server update failed", owner: call.owner, sessionID: session.sessionID)
        }
        guard let current = matchingCall(session), !current.isEndingOrFinished else {
            await rtc.stop(session: session)
            return
        }
        await rtc.setMuted(current.isMuted)
        await rtc.setSpeaker(current.isSpeakerEnabled)
        if current.isVideo, !current.isVideoEnabled {
            await rtc.setVideo(false)
        }
    }

    func sendEnd(callID: UUID, reason: XMPPCallReason) async {
        guard var call = activeCall, call.id == callID, let sessionID = call.sessionID else { return }
        call.phase = .ending
        activeCall = call
        await rtc.stop(session: call.session)
        guard let current = activeCall, current.id == callID else { return }
        if case .finished = current.phase { return }
        call = current
        do {
            let operation = try await runtime.endCall(sessionID: sessionID, reason: reason, account: call.owner)
            track(operation, as: .end(callID), account: call.owner)
        } catch {
            log("call end failed", owner: call.owner, callID: call.id, error: error)
            await finish(callID: call.id, reason: finishReason(reason), reportCallKit: true)
        }
    }

    func failMedia(_ call: Call, reason: Call.FinishReason) async {
        guard !call.isEndingOrFinished else { return }
        guard let session = call.session else {
            await finish(callID: call.id, reason: reason, reportCallKit: true)
            return
        }
        var updated = call
        updated.phase = .ending
        updated.localFailureReason = reason
        activeCall = updated
        await rtc.stop(session: session)
        guard let current = activeCall, current.id == call.id else { return }
        if case .finished = current.phase { return }
        do {
            let operation = try await runtime.reportCallMediaState(.failed, sessionID: session.sessionID, account: call.owner)
            track(operation, as: .media(call.id), account: call.owner)
        } catch {
            await finish(callID: call.id, reason: reason, reportCallKit: true)
        }
    }
}

extension CallsModel {
    nonisolated static func shouldRetryOutgoingStart(_ error: any Error) -> Bool {
        guard let error = error as? XMPPError else { return false }
        return error.code == Int32(AXC_STATUS_INTERRUPTED.rawValue) ||
            error.code == Int32(AXC_STATUS_CLOSED.rawValue) ||
            error.code == Int32(AXC_STATUS_IO.rawValue)
    }

    nonisolated static func outgoingStartFailureReason(_ error: any Error) -> Call.FinishReason {
        guard let error = error as? XMPPError else { return .applicationError }
        switch error.code {
        case Int32(AXC_STATUS_BUSY.rawValue):
            return .busy

        case Int32(AXC_STATUS_TIMEOUT.rawValue):
            return .timeout

        default:
            return .applicationError
        }
    }

    nonisolated static func bindStartSession(
        operationID: XMPPOperationID,
        result: XMPPActionResult,
        call: inout Call
    ) -> Bool {
        guard call.startOperationID == operationID, call.sessionID == nil, let sessionID = result.sessionID else {
            return false
        }
        call.startOperationID = nil
        call.sessionID = sessionID
        call.signalingState = .outgoingProposed
        return true
    }

    nonisolated static func isAnsweredElsewhere(_ event: XMPPCallEvent, call: Call) -> Bool {
        call.direction == .incoming &&
            call.signalingOrigin == .jmi &&
            event.state == .proceeded &&
            !event.selectedHere
    }

    nonisolated static func shouldCancelRestoredOutgoingProposal(
        account: BareJID,
        sessionID: String,
        activeCall: Call?
    ) -> Bool {
        guard let activeCall else { return true }
        guard activeCall.owner == account, activeCall.direction == .outgoing else { return true }
        guard !activeCall.isEndingOrFinished else { return true }
        guard let localSessionID = activeCall.sessionID else { return false }
        return localSessionID != sessionID
    }
}

private extension CallsModel {
    func finish(callID: UUID, reason: Call.FinishReason, reportCallKit: Bool) async {
        guard var call = activeCall, call.id == callID else { return }
        if case .finished = call.phase { return }
        let suppressUI = call.direction == .incoming && !call.isAnswered
        call.phase = .finished(reason)
        call.finishedAt = Date()
        activeCall = call
        await rtc.stop(session: call.session)
        if call.direction == .outgoing, call.sessionID == nil, let operationID = call.startOperationID {
            cancelledStartAccounts[operationID] = call.owner
        }
        cancelOperationTasks(for: callID)
        pendingLocalICE.removeValue(forKey: callID)
        pendingRemoteICE.removeValue(forKey: callID)

        if reportCallKit {
            let endedReason = Self.callKitReason(reason)
            if call.isKnownToCallKit {
                callKit.reportEnded(call, reason: endedReason)
            } else if call.direction == .incoming {
                pendingCallKitEndReasons[call.id] = endedReason
            }
        }

        if suppressUI {
            activeCall = nil
            return
        }
        guard !reason.keepsScreenVisible else { return }
        cleanupTask?.cancel()
        cleanupTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, self?.activeCall?.id == callID else { return }
            self?.activeCall = nil
        }
    }

    func matchingCall(_ event: XMPPCallEvent, account: BareJID) -> Call? {
        guard
            let call = activeCall,
            call.owner == account,
            let sessionID = event.sessionID,
            sessionID == call.sessionID
        else { return nil }
        return call
    }

    func matchingCall(_ session: CallSessionIdentity) -> Call? {
        guard let call = activeCall, call.id == session.callID, call.sessionID == session.sessionID else {
            return nil
        }
        return call
    }

    func update(_ session: CallSessionIdentity, mutate: (inout Call) -> Void) {
        guard var call = matchingCall(session) else { return }
        mutate(&call)
        activeCall = call
    }

    func contactName(_ peer: BareJID, account: BareJID) async -> String {
        let snapshot = try? await runtime.rosterSnapshot(for: account)
        return snapshot?.items.first(where: { $0.jid == peer })?.name ?? peer.rawValue
    }

    func isKnownContact(_ peer: BareJID, account: BareJID) async -> Bool {
        if peer == account { return true }
        guard let snapshot = try? await runtime.rosterSnapshot(for: account) else { return false }
        return snapshot.items.contains { $0.jid == peer }
    }
    // swiftlint:disable:next file_length
}
