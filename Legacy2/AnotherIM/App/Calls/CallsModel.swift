import another_xmpp
import Foundation
import SwiftUI

@MainActor
final class CallsModel: ObservableObject {
    @Published private(set) var activeCall: Call?

    private let clients: ClientsRuntime
    private let kit = CallKitController()
    private let rtc = WebRTCWrapper()
    private var admissionFilter = CallAdmissionFilter()
    private var clientEventsTask: Task<Void, Never>?
    private var kitEventsTask: Task<Void, Never>?
    private var rtcEventsTask: Task<Void, Never>?

    init(clients: ClientsRuntime) {
        self.clients = clients
    }

    func start() {
        guard clientEventsTask == nil else { return }
        clientEventsTask = Task { [weak self] in
            guard let self else { return }
            let events = await clients.eventsStream()
            for await event in events {
                await handle(event)
            }
        }
        let kitEvents = kit.events
        kitEventsTask = Task { [weak self] in
            for await event in kitEvents {
                await self?.handle(event)
            }
        }
        rtcEventsTask = Task { [weak self] in
            guard let self else { return }
            for await event in await rtc.events {
                await handle(event)
            }
        }
    }

    func stop() {
        clientEventsTask?.cancel()
        kitEventsTask?.cancel()
        rtcEventsTask?.cancel()
        clientEventsTask = nil
        kitEventsTask = nil
        rtcEventsTask = nil
        activeCall = nil
        Task {
            await rtc.stop()
        }
    }

    func startOutgoing(owner: BareJID, peer: BareJID, name: String, media: JingleMedia) {
        guard activeCall == nil else { return }
        let call = Call(
            id: UUID(),
            sid: UUID().uuidString,
            owner: owner,
            peer: peer,
            name: name,
            direction: .outgoing,
            media: media,
            phase: .preparing,
            isVideoEnabled: media == .video
        )
        activeCall = call
        Task {
            await requestOutgoingStart(call)
        }
    }

    func answer(_ callId: UUID) {
        guard let call = activeCall, call.id == callId else { return }
        Task {
            await requestIncomingAnswer(call)
        }
    }

    func end(_ callId: UUID) {
        guard let call = activeCall, call.id == callId else { return }
        kit.end(call)
    }

    func toggleMute() {
        guard var call = activeCall else { return }
        call.isMuted.toggle()
        activeCall = call
        Task {
            await rtc.setMuted(call.isMuted)
        }
    }

    func toggleSpeaker() {
        guard var call = activeCall else { return }
        call.isSpeakerEnabled.toggle()
        activeCall = call
        Task {
            await rtc.setSpeaker(call.isSpeakerEnabled)
        }
    }

    func toggleVideo() {
        guard var call = activeCall else { return }
        guard call.isVideo else { return }
        call.isVideoEnabled.toggle()
        activeCall = call
        Task {
            await rtc.setVideo(call.isVideoEnabled)
        }
    }

    func switchCamera() {
        Task {
            await rtc.switchCamera()
        }
    }

    func updateAdmissionSettings(_ settings: CallAdmissionSettingsSnapshot) {
        admissionFilter = CallAdmissionFilter(settings: settings)
    }

    func attachRenderers() {
        Task {
            await rtc.attachLocalRenderer()
            await rtc.attachRemoteRenderer()
        }
    }
}

private extension CallsModel {
    func handle(_ runtimeEvent: ClientRuntimeEvent) async {
        guard case let .jingle(event) = runtimeEvent.event else { return }

        switch event {
        case let .incomingProposal(from, sid, media):
            await handleIncoming(owner: runtimeEvent.owner, from: from, sid: sid, media: media)

        case let .ringing(_, sid):
            update(sid: sid) { $0.phase = .ringing }

        case let .proceed(_, sid, _):
            guard let call = activeCall, call.sid == sid else { return }
            update(sid: sid) { $0.phase = .connecting }
            await rtc.makeOffer(session: call.session)

        case let .offer(_, sid, sdp):
            guard let call = activeCall, call.sid == sid else { return }
            update(sid: sid) { $0.phase = .connecting }
            await rtc.applyOffer(session: call.session, sdp: sdp)

        case let .answer(_, sid, sdp):
            guard let call = activeCall, call.sid == sid else { return }
            await rtc.applyAnswer(session: call.session, sdp: sdp)

        case let .ice(_, sid, candidate):
            guard let call = activeCall, call.sid == sid else { return }
            let ice = WebRTCWrapper.Ice(
                sdp: candidate.sdp,
                mid: candidate.sdpMid,
                index: candidate.sdpMLineIndex
            )
            await rtc.addRemoteIce(session: call.session, ice: ice)

        case let .ended(from, sid, reason):
            guard isOwnJid(from, owner: runtimeEvent.owner) == false else { return }
            await finish(sid: sid, reason: finishReason(reason), report: true)

        case let .acceptedElsewhere(sid, _):
            await finish(sid: sid, reason: .acceptedElsewhere, report: true)

        case .failed:
            guard let call = activeCall, call.owner == runtimeEvent.owner else { return }
            await finish(sid: call.sid, reason: .failed, report: true)
        }
    }

    func handle(_ event: CallKitController.Event) async {
        switch event {
        case let .start(callId):
            guard activeCall?.id == callId else { return }
            await startActiveOutgoingCall()

        case let .answer(callId):
            guard activeCall?.id == callId else { return }
            await acceptActiveCall()

        case let .end(callId):
            guard activeCall?.id == callId else { return }
            await endActiveCall()

        case let .failed(callId, _):
            guard let call = activeCall, call.id == callId else { return }
            if call.isIncomingRinging {
                try? await clients.send(.init(owner: call.owner, action: .jingle(.declineIncoming(sid: call.sid))))
            }
            await finish(reason: .failed, report: false)

        case let .audioSession(enabled):
            await rtc.configureAudioSession(enabled: enabled)

        case .reset:
            if let call = activeCall {
                await rtc.stop(session: call.session)
            }
            activeCall = nil
        }
    }

    func handle(_ event: WebRTCWrapper.Event) async {
        switch event {
        case let .localOffer(session, sdp):
            try? await send(session, .jingle(.submitLocalOffer(sid: session.sid, sdp: sdp)))

        case let .localAnswer(session, sdp):
            try? await send(session, .jingle(.submitLocalAnswer(sid: session.sid, sdp: sdp)))

        case let .localIce(session, ice):
            let candidate = JingleICECandidate(sdp: ice.sdp, sdpMid: ice.mid, sdpMLineIndex: ice.index)
            try? await send(session, .jingle(.sendLocalICE(sid: session.sid, candidate: candidate)))

        case let .connected(session):
            guard let call = activeCall, call.session == session else { return }
            update(sid: session.sid) {
                $0.phase = .connected
                $0.connectedAt = Date()
            }
            if let activeCall {
                kit.reportConnected(activeCall)
            }

        case let .failed(session):
            guard let call = activeCall, call.session == session else { return }
            try? await clients.send(.init(owner: call.owner, action: .jingle(.hangup(sid: call.sid))))
            await finish(sid: session.sid, reason: .failed, report: true)

        case let .localVideo(session, available):
            update(sid: session.sid) { $0.isLocalVideoAvailable = available }
            await rtc.attachLocalRenderer()

        case let .remoteVideo(session, available):
            update(sid: session.sid) { $0.isRemoteVideoAvailable = available }
            await rtc.attachRemoteRenderer()

        case let .muted(session, muted):
            update(sid: session.sid) { $0.isMuted = muted }

        case let .speaker(session, enabled):
            update(sid: session.sid) { $0.isSpeakerEnabled = enabled }
        }
    }

    func handleIncoming(owner: BareJID, from: String, sid: String, media: JingleMedia) async {
        guard activeCall == nil else {
            try? await clients.send(.init(owner: owner, action: .jingle(.declineIncoming(sid: sid))))
            return
        }
        let peerRaw = from.components(separatedBy: "/").first ?? from
        guard let peer = try? BareJID(peerRaw) else { return }
        guard admissionFilter.shouldRing(owner: owner, peer: peer, media: media) else {
            try? await clients.send(.init(owner: owner, action: .jingle(.declineIncoming(sid: sid))))
            return
        }

        let call = Call(
            id: UUID(),
            sid: sid,
            owner: owner,
            peer: peer,
            name: peer.rawValue,
            direction: .incoming,
            media: media,
            phase: .ringing,
            isVideoEnabled: media == .video
        )
        activeCall = call
        kit.reportIncoming(call)
        try? await clients.send(.init(owner: owner, action: .jingle(.reportIncomingRinging(sid: sid))))
    }

    func requestIncomingAnswer(_ call: Call) async {
        guard activeCall?.id == call.id else { return }
        guard await CallPermissions.check(video: call.isVideo) else {
            try? await clients.send(.init(owner: call.owner, action: .jingle(.declineIncoming(sid: call.sid))))
            await finish(sid: call.sid, reason: .permissionDenied, report: true)
            return
        }

        guard activeCall?.id == call.id else { return }
        kit.answer(call)
    }

    func requestOutgoingStart(_ call: Call) async {
        guard activeCall?.id == call.id else { return }
        guard await CallPermissions.check(video: call.isVideo) else {
            await finish(sid: call.sid, reason: .permissionDenied, report: false)
            return
        }

        guard activeCall?.id == call.id else { return }
        kit.start(call)
    }

    func startActiveOutgoingCall() async {
        guard var call = activeCall else { return }

        call.phase = .ringing
        activeCall = call
        kit.reportConnecting(call)
        await rtc.start(session: call.session, video: call.isVideo)
        try? await clients.send(.init(
            owner: call.owner,
            action: .jingle(.reset)
        ))
        try? await clients.send(.init(
            owner: call.owner,
            action: .jingle(.startOutgoing(to: call.peer, sid: call.sid, media: call.media))
        ))
    }

    func acceptActiveCall() async {
        guard var call = activeCall else { return }
        guard await CallPermissions.check(video: call.isVideo) else {
            try? await clients.send(.init(owner: call.owner, action: .jingle(.declineIncoming(sid: call.sid))))
            await finish(reason: .permissionDenied, report: true)
            return
        }

        call.phase = .connecting
        activeCall = call
        await rtc.start(session: call.session, video: call.isVideo)
        try? await clients.send(.init(owner: call.owner, action: .jingle(.acceptIncoming(sid: call.sid))))
    }

    func endActiveCall() async {
        guard let call = activeCall else { return }
        update(sid: call.sid) { $0.phase = .ending }
        await rtc.stop(session: call.session)

        if call.isIncomingRinging {
            try? await clients.send(.init(owner: call.owner, action: .jingle(.declineIncoming(sid: call.sid))))
        } else {
            try? await clients.send(.init(owner: call.owner, action: .jingle(.hangup(sid: call.sid))))
        }

        await finish(sid: call.sid, reason: .ended, report: false)
    }

    func finish(reason: Call.FinishReason, report: Bool) async {
        guard let call = activeCall else { return }
        await finish(sid: call.sid, reason: reason, report: report)
    }

    func finish(sid: String, reason: Call.FinishReason, report: Bool) async {
        guard var call = activeCall, call.sid == sid else { return }
        call.phase = .finished(reason)
        activeCall = call
        await rtc.stop(session: call.session)

        if report {
            kit.reportEnded(call)
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard self.activeCall?.sid == sid else { return }
            self.activeCall = nil
        }
    }

    func send(_ session: CallSessionIdentity, _ action: ClientAction) async throws {
        guard let call = activeCall, call.session == session else { return }
        try await clients.send(.init(owner: call.owner, action: action))
    }

    func update(sid: String, _ mutate: (inout Call) -> Void) {
        guard var call = activeCall, call.sid == sid else { return }
        mutate(&call)
        activeCall = call
    }

    func isOwnJid(_ jid: String, owner: BareJID) -> Bool {
        let bare = jid.components(separatedBy: "/").first ?? jid
        return bare == owner.rawValue
    }

    func finishReason(_ reason: String) -> Call.FinishReason {
        switch reason.lowercased() {
        case "busy":
            return .busy

        case "cancel", "retract":
            return .retracted

        default:
            return .ended
        }
    }
}
