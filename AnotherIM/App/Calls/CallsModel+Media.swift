import AVFoundation
import Foundation

/// The camera's side of the media layer, as the model drives it: `WebRTCWrapper`, or the tests' fake.
protocol CallCameraMedia: Sendable {
    /// the camera bound to a video line the call already sends on; false when there is none
    func useCameraSlot(pc: String) async -> Bool
    /// a video line of ours and the offer for it, unless no offer could be made now or the camera would not start
    func addVideo(pc: String) async -> CallVideoOffer
    /// whether the one-to-one call's camera may capture
    func setCameraWanted(_ wanted: Bool) async
    func switchCamera() async
}

extension WebRTCWrapper: CallCameraMedia {}

enum CallVideoOffer: Equatable, Sendable {
    case sent
    case notNow
    /// nothing offered: the media layer's `cameraFailed` says why
    case cameraFailed
}

/// where our camera stands besides the user's choice while the app is away
struct CallCameraAway: Equatable {
    /// the system's picture in picture shows the call
    var systemPiPActive = false
    /// the capture session was let use the camera while multitasking (`CameraMultitasking`)
    var multitasking = false
    /// the system has the camera: picture in picture put aside, the phone locked
    var interrupted = false

    /// away, the camera runs only in the system's picture in picture, let multitask and not taken by the system
    var runsAway: Bool {
        systemPiPActive && multitasking && !interrupted
    }
}

// MARK: - Our camera
// off → pending → on, or refused: a tap asks for the camera's permission, then puts the camera on a video line the
// call has, or offers one; the peer's answer (`Renegotiated`) says on or refused. a tap while on is a mute, no
// renegotiation. the camera captures only while its intent is on and the app may send it (`CallRules.sendsCamera`)
extension CallsModel {
    func toggleCamera() {
        guard let call, CallRules.showsCameraButton(call) else { return }
        if CallRules.cameraBlocked(call), let network = call.noVideoThrough {
            showNotice(CallCameraRefusal.gateway(network).notice(name: call.name))
            return
        }
        switch call.camera {
        case .on, .pending:
            cameraOff(call.id)

        case .off, .refused:
            if case .refused = call.camera { dismissNotice() }
            update(call.id) { $0.camera = .pending }
            let sid = call.id
            Task { [weak self] in await self?.askForCamera(sid) }
        }
    }

    func flipCamera() {
        guard let call, CallRules.showsFlipButton(call) else { return }
        inLane { [cameraMedia] in await cameraMedia.switchCamera() }
    }

    func askForCamera(_ sid: String) async {
        let refusal = await cameraPermission()
        guard let call, call.id == sid, call.camera == .pending else { return }
        if let refusal {
            refuseCamera(sid, refusal)
            return
        }
        await putCameraOn(sid)
    }

    /// a call through a gateway that started without video never takes any: the Camera button says so before a tap
    func learnGateway(_ sid: String, account: BareJID, peer: BareJID) {
        Task { [weak self, api, gatewayNetwork] in
            guard let network = await gatewayNetwork(peer, account, api), let self else { return }
            guard !ledger.offeredVideo, !ledger.hasVideoLine else { return }
            update(sid) { $0.noVideoThrough = network }
        }
    }

    /// the call is live: a camera asked for before it was is put on now
    func cameraCallLive() {
        guard let call, call.camera == .pending, !ledger.offerOut, !ledger.retryAfterPeers else { return }
        let sid = call.id
        Task { [weak self] in await self?.putCameraOn(sid) }
    }

    /// on a line the call sends video on, or on a line of ours the peer is offered; before the call is live it waits
    func putCameraOn(_ sid: String) async {
        guard let call, call.id == sid, call.camera == .pending, call.phase == .live, let pc = ledger.pc else { return }
        // asked again after a crossing, the first ask's time still runs
        if cameraTimeout == nil {
            cameraTimeout = Task { [weak self, cameraPendingLimit] in
                try? await Task.sleep(for: cameraPendingLimit)
                guard !Task.isCancelled, let self, self.call?.id == sid, self.call?.camera == .pending else { return }
                log("camera: no word on our video in time", sid: sid)
                refuseCamera(sid, .engine)
            }
        }
        syncCamera()
        if await cameraMedia.useCameraSlot(pc: pc) {
            guard self.call?.id == sid else { return }
            ledger.hasVideoLine = true
            syncCamera()
            if self.call?.isSelfViewRendering == true { cameraIsOn(sid) }
            return
        }
        guard self.call?.id == sid, self.call?.camera == .pending else { return }
        ledger.offerOut = true
        switch await cameraMedia.addVideo(pc: pc) {
        case .sent:
            break

        case .notNow:
            ledger.offerOut = false
            refuseCamera(sid, .busy)

        case .cameraFailed:
            ledger.offerOut = false
        }
    }

    func cameraOff(_ sid: String) {
        cameraTimeout?.cancel()
        cameraTimeout = nil
        ledger.retryAfterPeers = false
        update(sid) { $0.camera = .off }
    }

    func refuseCamera(_ sid: String, _ refusal: CallCameraRefusal) {
        cameraTimeout?.cancel()
        cameraTimeout = nil
        ledger.offerOut = false
        ledger.retryAfterPeers = false
        update(sid) {
            $0.camera = .refused(refusal)
            if case .gateway(let network) = refusal { $0.noVideoThrough = network }
        }
        guard let call, call.id == sid else { return }
        showNotice(refusal.notice(name: call.name))
    }

    /// the camera would not capture: refused as such while it is asked for or on
    func cameraFailed(_ refusal: CallCameraRefusal) {
        guard let call, call.isLive, call.camera == .pending || call.camera == .on else { return }
        log("camera: failed", sid: call.id, message: "\(refusal)")
        refuseCamera(call.id, refusal)
    }

    /// the camera is on: the earpiece gives way to the loudspeaker, a headset stays
    func cameraIsOn(_ sid: String) {
        cameraTimeout?.cancel()
        cameraTimeout = nil
        guard let call, call.id == sid, call.camera == .pending else { return }
        let route = CallRules.routeForCameraOn(call.route)
        update(sid) { $0.camera = .on }
        guard route != call.route else { return }
        chooseSpeaker(true)
    }

    /// `calls Renegotiated {video_local, video_remote, rejected, reason}`: a renegotiation is over, ours or the peer's
    func renegotiated(_ sid: String, _ event: TackyTypes.CallsRenegotiatedEvent) {
        guard let call, call.id == sid, call.isLive else { return }
        log("renegotiated", sid: sid, message: "local=\(event.videoLocal) remote=\(event.videoRemote) rejected=\(event.rejected ?? false) reason=\(AppLogger.word(event.reason ?? ""))")
        ledger.hasVideoLine = event.videoLocal
        if call.peerMedia.sendsVideo != event.videoRemote {
            update(sid) { $0.peerMedia.sendsVideo = event.videoRemote }
        }
        let wasOurs = ledger.offerOut
        ledger.offerOut = false
        if event.rejected == true {
            guard wasOurs, self.call?.camera == .pending else {
                syncCamera()
                return
            }
            var refusal = Self.cameraRefusal(event.reason ?? "")
            if refusal == .gateway(.bridge), let network = self.call?.noVideoThrough {
                refusal = .gateway(network)
            }
            if refusal == .busy {
                // crossed by the peer's offer, which rolled ours back: asked again once it is over
                ledger.retryAfterPeers = true
            } else {
                refuseCamera(sid, refusal)
            }
            syncCamera()
            return
        }
        switch self.call?.camera {
        case .pending:
            if wasOurs, event.videoLocal {
                cameraIsOn(sid)
            } else if ledger.retryAfterPeers {
                ledger.retryAfterPeers = false
                Task { [weak self] in await self?.putCameraOn(sid) }
            }

        case .on where !event.videoLocal:
            // the peer removed the line our camera was on
            cameraOff(sid)

        default:
            break
        }
        syncCamera()
    }

    /// the engine's reason for our offer refused, in the camera's terms
    nonisolated static func cameraRefusal(_ reason: String) -> CallCameraRefusal {
        if reason.contains("renegotiation is under way") { return .busy }
        if reason.contains("a Matrix call") { return .gateway(.matrix) }
        if reason.contains("through a gateway") { return .gateway(.bridge) }
        if reason.contains("the peer") || reason.contains("no answer") { return .peer }
        return .engine
    }

    /// what the camera may do now, told to the media layer and to the engine once each time it changes
    func syncCamera() {
        guard let call, call.isLive else {
            setCameraWanted(false)
            return
        }
        let intent = call.camera == .on || call.camera == .pending
        let sends = CallRules.sendsCamera(intentOn: intent, inFront: inFront || away.runsAway)
        let paused = intent && !sends
        if call.isCameraPausedAway != paused {
            update(call.id) { $0.isCameraPausedAway = paused }
            return
        }
        setCameraWanted(sends)
        guard ledger.hasVideoLine, call.phase == .live, sends != (ledger.toldCamera ?? true) else { return }
        ledger.toldCamera = sends
        inLane { [api] in await api.callsSetVideo(call.account.rawValue, sid: call.id, on: sends) }
    }

    func setCameraWanted(_ wanted: Bool) {
        guard wanted != ledger.cameraWanted else { return }
        ledger.cameraWanted = wanted
        inLane { [cameraMedia] in await cameraMedia.setCameraWanted(wanted) }
    }

    /// The call shows in the system's picture in picture (`CallSystemPiP`), where our camera may run on with the app away.
    var isSystemPiPActive: Bool {
        away.systemPiPActive
    }

    func setSystemPiPActive(_ active: Bool) {
        away.systemPiPActive = active
        if active, screen.stage.fold == .bar {
            screen.stage.fold = .pip
        } else if !active, screen.stage.fold == .pip {
            screen.stage.fold = .bar
        }
        syncCamera()
    }

    /// What the capture session says of our camera: let run while multitasking, taken by the system now.
    func cameraAccessChanged(multitasking: Bool, interrupted: Bool) {
        away.multitasking = multitasking
        away.interrupted = interrupted
        syncCamera()
    }
}

// MARK: - The engine's word on the media
extension CallsModel {
    func handleMediaEvent(_ name: String, sid: String, args: JSONValue) {
        switch name {
        case "Warning":
            update(sid) { $0.warning = args["reason"].stringValue }

        case "Encryption":
            update(sid) {
                $0.security.encryption = args["encryption"].stringValue
                $0.security.trust = args["trust"].stringValue
            }

        case "Security":
            update(sid) {
                let encryption = args["encryption"].stringValue
                $0.security = CallSecurity(
                    encryption: encryption,
                    trust: encryption == "omemo" ? args["trust"].stringValue : "",
                    sas: CallSASEmoji.parse(emoji: args["sas_emoji"], names: args["sas_names"])
                )
            }

        case "VideoEnded":
            update(sid) {
                $0.isPeerVideoRendering = false
                $0.isSelfViewRendering = false
            }

        case "PeerState":
            // the whole state after the change, every time
            let state = TackyTypes.CallsPeerStateEvent(fromWire: args)
            update(sid) {
                $0.peerMedia.videoMuted = state.videoMuted
                $0.peerMedia.audioMuted = state.audioMuted
                $0.peerMedia.held = state.held
            }

        case "Renegotiated":
            renegotiated(sid, TackyTypes.CallsRenegotiatedEvent(fromWire: args))

        default:
            // VideoTrack, VideoPreview: on this backend they say a sender or a receiver was attached, not that video
            // is drawn; the peer connection's own events say that
            break
        }
    }

    /// the peer connection's answers: the engine's to forward, the call's video to show
    func handleMedia(_ event: WebRTCWrapper.Event) async {
        switch event {
        case .host(let pc, let type, let fields):
            await api.mediaHostEvent(pc: pc, type: type, fields: fields)

        case .localVideo(let pc, let available):
            guard let call, call.isLive, pc == ledger.pc else { return }
            update(call.id) { $0.isSelfViewRendering = available }
            if available, call.camera == .pending, !ledger.offerOut, !ledger.retryAfterPeers {
                cameraIsOn(call.id)
            }

        case .camera(let pc, let mirrored):
            guard let call, call.isLive, pc == ledger.pc else { return }
            update(call.id) { $0.isSelfViewMirrored = mirrored }

        case .remoteVideo(let pc, let available):
            guard let call, call.isLive, pc == ledger.pc else { return }
            update(call.id) {
                $0.isPeerVideoRendering = available
                if available { $0.peerMedia.sendsVideo = true }
            }

        case .cameraAccess(let pc, let multitasking, let interrupted):
            guard pc == ledger.pc else { return }
            cameraAccessChanged(multitasking: multitasking, interrupted: interrupted)

        case .cameraFailed(let pc, let refusal):
            guard pc == ledger.pc else { return }
            cameraFailed(refusal)

        case .diagnostic(let pc, let message, let fields):
            logger.log("[calls]", .info, message, fields.merging(["pc": pc]) { current, _ in current })
        }
    }
}

// MARK: - The sound's route, the screen kept awake, the proximity sensor, CallKit's video
extension CallsModel {
    func currentRoute() -> CallAudioRoute {
        CallAudioRoute.current(audioOutputs())
    }

    func routeChanged() {
        guard let call else { return }
        let route = currentRoute()
        guard route != call.route else { return }
        update(call.id) { $0.route = route }
    }

    func toggleSpeaker() {
        guard let call, call.isLive else { return }
        chooseSpeaker(call.route != .speaker)
    }

    /// the loudspeaker on or off; one the system refuses leaves the route as it was
    func chooseSpeaker(_ on: Bool) {
        guard let call, call.isLive else { return }
        let sid = call.id
        ledger.speakerChosen = on
        inLane { [weak self] in
            guard let self, await setSpeakerOverride(on) else { return }
            update(sid) { $0.route = $0.route.choosingSpeaker(on) }
        }
    }

    /// every change of the call or of the bar passes here, its end too, so the flag never outlives the call
    func keepScreenAwake(stage: CallStage) {
        let awake = CallRules.keepsScreenAwake(call, stage: stage)
        guard awake != isScreenKeptAwake else { return }
        isScreenKeptAwake = awake
        setScreenAwake(awake)
    }

    /// every change of the call or of the sound's route passes here, the call's end too, so the sensor never
    /// outlives the call
    func monitorProximity() {
        let monitored = CallRules.monitorsProximity(call)
        guard monitored != isProximityMonitored else { return }
        isProximityMonitored = monitored
        setProximityMonitored(monitored)
    }

    /// CallKit hears whether video is in play while the call is live, each time it changes
    func syncCallKitVideo() {
        guard let call, call.isKnownToCallKit, call.phase == .live, !ledger.endedByCallKit else { return }
        let hasVideo = CallRules.callKitHasVideo(call)
        guard hasVideo != ledger.toldCallKitVideo else { return }
        ledger.toldCallKitVideo = hasVideo
        callKit.reportVideo(call, hasVideo: hasVideo)
    }
}
