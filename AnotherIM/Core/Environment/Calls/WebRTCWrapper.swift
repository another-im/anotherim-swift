import another_logger_swift
import Foundation
import WebRTC

final actor WebRTCWrapper {
    private let logger: LogSink
    private let factory: RTCPeerConnectionFactory
    private let defaultIce = RTCIceServer(urlStrings: [
        "stun:stun.l.google.com:19302",
        "stun:stun.l.google.com:5349",
        "stun:stun1.l.google.com:3478",
        "stun:stun1.l.google.com:5349",
        "stun:stun2.l.google.com:19302",
        "stun:stun2.l.google.com:5349",
        "stun:stun3.l.google.com:3478",
        "stun:stun3.l.google.com:5349",
        "stun:stun4.l.google.com:19302",
        "stun:stun4.l.google.com:5349"
    ])

    private var peerConnection: RTCPeerConnection?
    private lazy var peerConnectionDelegate: PeerConnectionDelegate = .init(
        wrapper: self,
        logger: logger.scoped("peerConnectionDelegate", nil)
    )

    var events: AsyncStream<WebRTCWrapper.Event> {
        eventStream
    }

    private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: WebRTCWrapper.Event.self, bufferingPolicy: .unbounded)

    private var mediaConstrains: [String: String] = [:]
    private var videoCapturer: RTCVideoCapturer?
    private var localVideoTrack: RTCVideoTrack?
    private var remoteVideoTrack: RTCVideoTrack?
    private let videoRotationMocker = VideoRotationMocker()

    private let rtcAudioSession = RTCAudioSession.sharedInstance()

    private var isRemoteSessionApplied = false
    private var remoteCandidates: [IceCandidateDTO] = []
    private var disconnectTask: Task<Void, Never>?
    private var hasEverConnected = false

    private var localVideoSource: RTCVideoSource?
    private var currentCameraPosition: AVCaptureDevice.Position = .front

    private var hasVideo: Bool = false
    private var isLocalVideoCapturing: Bool = false

    init(logger: LogSink) {
        self.logger = logger

        RTCInitializeSSL()
        let videoEncoderFactory = RTCDefaultVideoEncoderFactory()
        let videoDecoderFactory = RTCDefaultVideoDecoderFactory()
        factory = RTCPeerConnectionFactory(
            encoderFactory: videoEncoderFactory,
            decoderFactory: videoDecoderFactory
        )
    }
}

extension WebRTCWrapper {
    func start(hasVideo: Bool) {
        self.hasVideo = hasVideo
        isRemoteSessionApplied = false
        remoteCandidates.removeAll()
        disconnectTask?.cancel()
        disconnectTask = nil
        hasEverConnected = false

        let peerConnection = createPeerConnection(iceServers: [defaultIce])
        guard let peerConnection else {
            fatalError("Could not create new RTCPeerConnection")
        }
        self.peerConnection = peerConnection
        createMediaSenders(hasVideo: hasVideo)

        self.peerConnection?.delegate = peerConnectionDelegate
        if hasVideo {
            mediaConstrains = [
                kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
                kRTCMediaConstraintsOfferToReceiveVideo: kRTCMediaConstraintsValueTrue
            ]
        } else {
            mediaConstrains = [
                kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
                kRTCMediaConstraintsOfferToReceiveVideo: kRTCMediaConstraintsValueFalse
            ]
        }

        eventContinuation.yield(.hasStarted)
    }

    func stop() {
        disconnectTask?.cancel()
        disconnectTask = nil
        hasEverConnected = false

        let localTrackBox = localVideoTrack.map(UncheckedSendableBox.init)
        let remoteTrackBox = remoteVideoTrack.map(UncheckedSendableBox.init)

        Task { @MainActor in
            if let localView = VideoRenderRegistry.local, let localTrackBox {
                localTrackBox.value.remove(localView)
            }

            if let remoteView = VideoRenderRegistry.remote, let remoteTrackBox {
                remoteTrackBox.value.remove(remoteView)
            }
        }

        stopCaptureLocalVideo()

        peerConnection?.close()
        peerConnection = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        localVideoSource = nil
        remoteCandidates.removeAll()
        isRemoteSessionApplied = false
        hasVideo = false
        isLocalVideoCapturing = false

        eventContinuation.yield(.hasStopped)
    }
}

private extension WebRTCWrapper {
    func createPeerConnection(iceServers: [RTCIceServer], forceRelay: Bool = false) -> RTCPeerConnection? {
        let config = RTCConfiguration()
        config.iceTransportPolicy = forceRelay ? .relay : .all
        config.iceServers = iceServers
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        config.rtcpMuxPolicy = .negotiate
        config.iceConnectionReceivingTimeout = 1000
        config.iceBackupCandidatePairPingInterval = 2000
        config.audioJitterBufferMaxPackets = 100

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                "DtlsSrtpKeyAgreement": kRTCMediaConstraintsValueTrue
            ],
            optionalConstraints: [
                "echoCancellation": kRTCMediaConstraintsValueTrue,
                "noiseSuppression": kRTCMediaConstraintsValueTrue,
                "VoiceActivityDetection": kRTCMediaConstraintsValueTrue
            ]
        )

        let logData = [
            "iceConnectionReceivingTimeout": "\(config.iceConnectionReceivingTimeout)",
            "iceBackupCandidatePairPingInterval": "\(config.iceBackupCandidatePairPingInterval)"
        ]
        logger.log("peerConnection", .debug, "peer connection created", logData, nil)
        return factory.peerConnection(with: config, constraints: constraints, delegate: nil)
    }

    private func createMediaSenders(hasVideo: Bool) {
        let audioConstrains = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let audioSource = factory.audioSource(with: audioConstrains)
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "audio-" + UUID().uuidString)
        peerConnection?.add(audioTrack, streamIds: ["-"])

        if hasVideo {
            let videoSource = factory.videoSource()
            localVideoSource = videoSource

            #if targetEnvironment(simulator)
                videoCapturer = RTCFileVideoCapturer(delegate: videoSource)
            #else
                videoCapturer = RTCCameraVideoCapturer(delegate: videoSource)
            #endif

            guard let videoCapturer else {
                logger.log("media", .debug, "Video capturer can't be nil!", nil, nil)
                fatalError("WebRTCWrapper error. Something wrong with video")
            }

            // some awful magic swizzling, boo...
            // see https://bugs.chromium.org/p/webrtc/issues/detail?id=10006#c2
            // swiftlint:disable:next implicitly_unwrapped_optional
            let aClass: AnyClass! = object_getClass(videoCapturer)
            let bClass: AnyClass! = object_getClass(videoRotationMocker)
            if videoCapturer.responds(to: NSSelectorFromString("updateOrientation")) {
                logger.log("media", .debug, "Swizzling method 'updateOrientation' of video capturer...", nil, nil)
                let swizzledMethod = class_getInstanceMethod(aClass, NSSelectorFromString("updateOrientation"))
                let replacementMethod = class_getInstanceMethod(bClass, NSSelectorFromString("dummyUpdateOrientation"))
                // swiftlint:disable:next force_unwrapping
                let replacementImplementation = method_getImplementation(replacementMethod!)
                // swiftlint:disable:next force_unwrapping
                method_setImplementation(swizzledMethod!, replacementImplementation)
            }
            let videoTrack = factory.videoTrack(with: videoSource, trackId: "video-" + UUID().uuidString)

            localVideoTrack = videoTrack
            peerConnection?.add(videoTrack, streamIds: ["-"])
            currentCameraPosition = .front
            startCaptureLocalVideo(cameraPosition: .front)
            eventContinuation.yield(.videoSourceChanged(.front))
        } else {
            eventContinuation.yield(.localVideoAvailabilityChanged(false))
        }
    }

    private final class VideoRotationMocker: NSObject {
        @objc func dummyUpdateOrientation() {}
    }
}

extension WebRTCWrapper {
    func generateOffer() {
        let constrains = RTCMediaConstraints(mandatoryConstraints: mediaConstrains, optionalConstraints: nil)
        peerConnection?.offer(for: constrains) { sdp, _ in
            guard let sdp = sdp else {
                self.logger.log("signaling", .debug, "Can't generate sdp offer for some reason", nil, nil)
                return
            }
            let sdpDto = SdpDTO.fromRTC(sdp)
            Task {
                await self.offerGenerated(sdp: sdpDto)
            }
        }
    }

    private func offerGenerated(sdp: SdpDTO) {
        peerConnection?.setLocalDescription(sdp.toRTC()) { _ in }
        eventContinuation.yield(.generatedOffer(sdp))
    }

    func generateAnswer() {
        let constrains = RTCMediaConstraints(mandatoryConstraints: mediaConstrains, optionalConstraints: nil)
        peerConnection?.answer(for: constrains) { sdp, _ in
            guard let sdp = sdp else {
                self.logger.log("signaling", .debug, "Can't generate sdp answer for some reason", nil, nil)
                return
            }
            let sdpDto = SdpDTO.fromRTC(sdp)
            Task {
                await self.answerGenerated(sdp: sdpDto)
            }
        }
    }

    private func answerGenerated(sdp: SdpDTO) {
        peerConnection?.setLocalDescription(sdp.toRTC()) { _ in }
        eventContinuation.yield(.generatedAnswer(sdp))
    }

    func setRemoteSdp(_ remoteSdp: SdpDTO) {
        let sdp = remoteSdp.toRTC()
        peerConnection?.setRemoteDescription(sdp) { error in
            let result: SignalingResult = error == nil ? .applied : .failed
            if result == .applied {
                self.isRemoteSessionApplied = true
                self.drainRemoteIce()
            }
            switch remoteSdp.kind {
            case .offer:
                self.eventContinuation.yield(.remoteOfferApplied(result))
            case .answer:
                self.eventContinuation.yield(.remoteAnswerApplied(result))
            }
        }
    }

    func setRemoteCandidate(_ remoteCandidate: IceCandidateDTO) {
        remoteCandidates.append(remoteCandidate)
        if isRemoteSessionApplied {
            drainRemoteIce()
        }
    }

    private func drainRemoteIce() {
        guard isRemoteSessionApplied else { return }

        let candidates = remoteCandidates.map { $0.toRTC() }
        remoteCandidates.removeAll()
        for candidate in candidates {
            peerConnection?.add(candidate) { error in
                let result: SignalingResult = error == nil ? .applied : .failed
                self.eventContinuation.yield(.remoteIceApplied(result))
            }
        }
    }

    func localCandidateGenerated(candidate: IceCandidateDTO) {
        eventContinuation.yield(.generatedLocalCandidate(candidate))
    }

    func peerConnectionStateChanged(_ state: WebRTCWrapper.PeerConnectionState) {
        switch state {
        case .connected:
            hasEverConnected = true
            disconnectTask?.cancel()
            disconnectTask = nil
            eventContinuation.yield(.connectionReady)

        case .connecting:
            disconnectTask?.cancel()
            disconnectTask = nil

        case .disconnected:
            disconnectTask?.cancel()

            let grace: Duration = hasEverConnected ? .seconds(8) : .seconds(15)
            disconnectTask = Task { [eventContinuation] in
                try? await Task.sleep(for: grace)
                guard Task.isCancelled == false else { return }
                eventContinuation.yield(.connectionBroken)
            }

        case .failed:
            disconnectTask?.cancel()
            disconnectTask = nil
            eventContinuation.yield(.connectionBroken)

        case .closed:
            disconnectTask?.cancel()
            disconnectTask = nil

        default:
            break
        }
    }
}

extension WebRTCWrapper {
    func startCaptureLocalVideo(cameraPosition position: AVCaptureDevice.Position) {
        guard let capturer = videoCapturer as? RTCCameraVideoCapturer else {
            logger.log("media", .debug, "Start capture local: video capturer broken or not ready", nil, nil)
            eventContinuation.yield(.localVideoAvailabilityChanged(false))
            return
        }

        guard
            let camera = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == position }),
            let format = RTCCameraVideoCapturer.supportedFormats(for: camera).sorted(by: { format1, format2 -> Bool in
                let width1 = CMVideoFormatDescriptionGetDimensions(format1.formatDescription).width
                let width2 = CMVideoFormatDescriptionGetDimensions(format2.formatDescription).width
                return width1 < width2
            }).last,
            let fps = format.videoSupportedFrameRateRanges.sorted(by: { $0.maxFrameRate < $1.maxFrameRate }).last
        else {
            logger.log("media", .debug, "Can't access to front camera (is permissions granted?)", nil, nil)
            eventContinuation.yield(.localVideoAvailabilityChanged(false))
            return
        }

        capturer.startCapture(with: camera, format: format, fps: Int(fps.maxFrameRate)) { error in
            let enabled = error == nil
            Task {
                await self.localCaptureStarted(position: position, enabled: enabled)
            }
        }
    }

    private func localCaptureStarted(position: AVCaptureDevice.Position, enabled: Bool) {
        isLocalVideoCapturing = enabled
        if enabled {
            logger.log("media", .debug, "Start capture local video", nil, nil)
            eventContinuation.yield(.videoSourceChanged(position))
            eventContinuation.yield(.videoStateChanged(enabled: true))
            eventContinuation.yield(.localVideoAvailabilityChanged(true))
        } else {
            logger.log("media", .debug, "Could not start local video capture", nil, nil)
            eventContinuation.yield(.videoStateChanged(enabled: false))
            eventContinuation.yield(.localVideoAvailabilityChanged(false))
        }
    }

    func stopCaptureLocalVideo() {
        guard let capturer = videoCapturer as? RTCCameraVideoCapturer else {
            logger.log("media", .debug, "Stop capture local: video capturer broken or not ready", nil, nil)
            eventContinuation.yield(.localVideoAvailabilityChanged(false))
            return
        }
        capturer.stopCapture {
            // stopped
        }
        isLocalVideoCapturing = false
        logger.log("media", .debug, "Stop capture local video", nil, nil)
        eventContinuation.yield(.localVideoAvailabilityChanged(false))
    }

    func switchCamera(_ position: AVCaptureDevice.Position) {
        currentCameraPosition = position
        guard hasVideo else { return }
        guard isLocalVideoCapturing else { return }
        stopCaptureLocalVideo()
        startCaptureLocalVideo(cameraPosition: position)
    }

    func configureAudioSession(enabled: Bool) {
        logger.log("media", .debug, "Configuring shared rtcAudioSession...", nil, nil)
        rtcAudioSession.lockForConfiguration()
        defer { rtcAudioSession.unlockForConfiguration() }

        do {
            try rtcAudioSession.setCategory(AVAudioSession.Category.playAndRecord)
            try rtcAudioSession.setMode(AVAudioSession.Mode.voiceChat)
            try rtcAudioSession.setActive(enabled)
        } catch {
            logger.log("media", .debug, "Error changeing AVAudioSession category: \(error)", nil, nil)
        }

        rtcAudioSession.useManualAudio = false
        rtcAudioSession.isAudioEnabled = enabled
        eventContinuation.yield(.audioSessionConfigured)
    }

    func refreshRemoteMedia() {
        guard let peerConnection else { return }

        let newTrack = peerConnection.transceivers
            .first { $0.mediaType == .video }?
            .receiver
            .track as? RTCVideoTrack

        if let newTrack {
            guard newTrack !== remoteVideoTrack else { return }
            remoteVideoTrack = newTrack
            eventContinuation.yield(.remoteVideoAvailabilityChanged(true))
        } else if remoteVideoTrack != nil {
            remoteVideoTrack = nil
            eventContinuation.yield(.remoteVideoAvailabilityChanged(false))
        }
    }
}

extension WebRTCWrapper {
    final class UncheckedSendableBox<T>: @unchecked Sendable {
        let value: T

        init(_ value: T) {
            self.value = value
        }
    }

    func tryAttachLocalRenderer() {
        guard let track = localVideoTrack else { return }
        let boxedTrack = UncheckedSendableBox(track)

        Task { @MainActor in
            guard let view = VideoRenderRegistry.local else { return }
            boxedTrack.value.add(view)
        }
    }

    func tryAttachRemoteRenderer() {
        guard let track = remoteVideoTrack else { return }
        let boxedTrack = UncheckedSendableBox(track)

        Task { @MainActor in
            guard let view = VideoRenderRegistry.remote else { return }
            boxedTrack.value.add(view)
        }
    }
}

extension WebRTCWrapper {
    func hideVideo() {
        setVideoEnabled(false)
        eventContinuation.yield(.videoStateChanged(enabled: false))
    }

    func showVideo() {
        setVideoEnabled(true)
        eventContinuation.yield(.videoStateChanged(enabled: true))
    }

    func muteAudio() {
        setAudioEnabled(false)
        eventContinuation.yield(.audioStateChanged(enabled: false))
    }

    func unmuteAudio() {
        setAudioEnabled(true)
        eventContinuation.yield(.audioStateChanged(enabled: true))
    }

    func speakerOff() {
        rtcAudioSession.lockForConfiguration()
        do {
            try rtcAudioSession.setCategory(AVAudioSession.Category.playAndRecord)
            try rtcAudioSession.overrideOutputAudioPort(.none)
        } catch {
            logger.log("media", .debug, "Error setting AVAudioSession category: \(error)", nil, nil)
        }
        rtcAudioSession.unlockForConfiguration()
        eventContinuation.yield(.speakerStateChanged(enabled: false))
    }

    func speakerOn() {
        rtcAudioSession.lockForConfiguration()
        do {
            try rtcAudioSession.setCategory(AVAudioSession.Category.playAndRecord)
            try rtcAudioSession.overrideOutputAudioPort(.speaker)
            try rtcAudioSession.setActive(true)
        } catch {
            logger.log("media", .debug, "Couldn't force audio to speaker: \(error)", nil, nil)
        }
        rtcAudioSession.unlockForConfiguration()
        eventContinuation.yield(.speakerStateChanged(enabled: true))
    }

    private func setAudioEnabled(_ isEnabled: Bool) {
        peerConnection?.transceivers
            .compactMap { $0.sender.track as? RTCAudioTrack }
            .forEach { $0.isEnabled = isEnabled }
    }

    private func setVideoEnabled(_ isEnabled: Bool) {
        guard hasVideo else { return }
        if isEnabled {
            guard isLocalVideoCapturing == false else { return }
            startCaptureLocalVideo(cameraPosition: currentCameraPosition)
        } else {
            guard isLocalVideoCapturing == true else { return }
            stopCaptureLocalVideo()
        }
    }
}

extension WebRTCWrapper {
    enum SignalingResult {
        case applied
        case failed
    }

    enum Event {
        case hasStarted
        case hasStopped
        case audioSessionConfigured
        case generatedOffer(WebRTCWrapper.SdpDTO)
        case generatedAnswer(WebRTCWrapper.SdpDTO)
        case remoteOfferApplied(SignalingResult)
        case remoteAnswerApplied(SignalingResult)
        case remoteIceApplied(SignalingResult)
        case generatedLocalCandidate(WebRTCWrapper.IceCandidateDTO)
        case connectionReady
        case connectionBroken
        case videoStateChanged(enabled: Bool)
        case audioStateChanged(enabled: Bool)
        case speakerStateChanged(enabled: Bool)
        case videoSourceChanged(AVCaptureDevice.Position)
        case localVideoAvailabilityChanged(Bool)
        case remoteVideoAvailabilityChanged(Bool)
    }
}
