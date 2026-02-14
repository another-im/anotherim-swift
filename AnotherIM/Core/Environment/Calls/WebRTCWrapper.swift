import another_logger_swift
import Foundation
import WebRTC

// TODO:
// 1. make "forceRelay" parameter (it forced to false now)
// 2. make ICEServes as parameter (its only defaults now)
// 3. instead of swizzling screen rotation make true handling (see func create media senders)
// 4. for now all logger events is "debug", make "error" where needed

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

    var events: AsyncStream<WebRTCWrapper.Event> { eventStream }
    private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: WebRTCWrapper.Event.self, bufferingPolicy: .unbounded)

    private var mediaConstrains: [String: String] = [:]
    private var videoCapturer: RTCVideoCapturer?
    private var localVideoTrack: RTCVideoTrack?
    private var remoteVideoTrack: RTCVideoTrack?

    private let rtcAudioSession = RTCAudioSession.sharedInstance()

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

// MARK: - Public START/STOP
extension WebRTCWrapper {
    func start(hasVideo: Bool) {
        let peerConnection = createPeerConnection(iceServers: [defaultIce])
        guard let peerConnection else {
            // this should never happen --> crash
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

    // TODO: fill it properly
    func stop() {
        stopCaptureLocalVideo()

        // if let renderer, let localVideoTrack {
        //     videoTrack.remove(localRenderer)
        // }

        peerConnection?.close()
        peerConnection = nil

        // audioTrack = nil
        // videoTrack = nil
        // videoSender = nil
        // localVideoSource = nil
        //
        // callUuid = nil
        // remoteSdpSet = false
        // pendingRemoteIce.removeAll()
        //
        // activeAudioSession = nil

        eventContinuation.yield(.hasStopped)
    }
}

// MARK: - Private
private extension WebRTCWrapper {
    func createPeerConnection(iceServers: [RTCIceServer], forceRelay: Bool = false) -> RTCPeerConnection? {
        let config = RTCConfiguration()
        config.iceTransportPolicy = forceRelay ? .relay : .all
        config.iceServers = iceServers

        // Unified plan is more superior than planB
        config.sdpSemantics = .unifiedPlan

        // gatherContinually will let WebRTC to listen to any network changes and send any new candidates to the other client
        config.continualGatheringPolicy = .gatherContinually

        // config.tcpCandidatePolicy = .disabled       // XEP-0176 doesn't support tcp
        config.rtcpMuxPolicy = .negotiate

        // aggressive pings to detect wifi - mobile handoffs better
        config.iceConnectionReceivingTimeout = 1000
        config.iceBackupCandidatePairPingInterval = 2000

        // bigger jitter buffer for better audio quality (2s, default: 1s)
        config.audioJitterBufferMaxPackets = 100

        // Define media constraints. DtlsSrtpKeyAgreement is required to be true to be able to connect with web browsers.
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
        return factory.peerConnection(
            with: config,
            constraints: constraints,
            delegate: nil
        )
    }

    private func createMediaSenders(hasVideo: Bool) {
        // Audio
        let audioConstrains = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let audioSource = factory.audioSource(with: audioConstrains)
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "audio-" + UUID().uuidString)
        peerConnection?.add(audioTrack, streamIds: ["-"])

        // Video
        if hasVideo {
            // see https://stackoverflow.com/a/43765394
            let videoSource = factory.videoSource()

            #if targetEnvironment(simulator)
                // videoCapturer = RTCFileVideoCapturer(delegate: videoSource)
                fatalError("add proper code here for simulator")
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
            // swiftlint:disable:next implicitly_unwrapped_optional
            let bClass: AnyClass! = object_getClass(self)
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
            remoteVideoTrack = peerConnection?.transceivers.first { $0.mediaType == .video }?.receiver.track as? RTCVideoTrack
        }

        // will it crash?
        func dummyUpdateOrientation() {
            logger.log("media", .debug, "Ignoring device orientation change in webrtc...", nil, nil)
        }
    }
}

// MARK: - Signaling
extension WebRTCWrapper {
    // OFFER
    func generateOffer() {
        let constrains = RTCMediaConstraints(
            mandatoryConstraints: mediaConstrains,
            optionalConstraints: nil
        )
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

    // ANSWER
    func generateAnswer() {
        let constrains = RTCMediaConstraints(
            mandatoryConstraints: mediaConstrains,
            optionalConstraints: nil
        )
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

    // REMOTE
    func setRemoteSdp(_ remoteSdp: SdpDTO) {
        let sdp = remoteSdp.toRTC()
        peerConnection?.setRemoteDescription(sdp) { error in
            let result: SignalingResult = error == nil ? .applied : .failed
            self.eventContinuation.yield(.remoteSdpApplied(result))
        }
    }

    func setRemoteCandidate(_ remoteCandidate: IceCandidateDTO) {
        let candidate = remoteCandidate.toRTC()
        peerConnection?.add(candidate) { error in
            let result: SignalingResult = error == nil ? .applied : .failed
            self.eventContinuation.yield(.remoteIceApplied(result))
        }
    }

    //
    func localCandidateGenerated(candidate: IceCandidateDTO) {
        eventContinuation.yield(.generatedLocalCandidate(candidate))
    }
}

// MARK: - Media
extension WebRTCWrapper {
    func startCaptureLocalVideo(renderer: RTCVideoRenderer, andCameraPosition position: AVCaptureDevice.Position) {
        guard let capturer = videoCapturer as? RTCCameraVideoCapturer else {
            logger.log("media", .debug, "Start capture local: video capturer broken or not ready", nil, nil)
            return
        }

        guard
            let frontCamera = (RTCCameraVideoCapturer.captureDevices().first { $0.position == position }),

            // choose highest res
            let format = (RTCCameraVideoCapturer.supportedFormats(for: frontCamera).sorted { format1, format2 -> Bool in
                let width1 = CMVideoFormatDescriptionGetDimensions(format1.formatDescription).width
                let width2 = CMVideoFormatDescriptionGetDimensions(format2.formatDescription).width
                return width1 < width2
            }).last,

            // choose highest fps
            let fps = (format.videoSupportedFrameRateRanges.sorted { $0.maxFrameRate < $1.maxFrameRate }.last)
        else {
            logger.log("media", .debug, "Can't access to front camera (is permissions granted?)", nil, nil)
            return
        }

        capturer.startCapture(
            with: frontCamera,
            format: format,
            fps: Int(fps.maxFrameRate)
        )

        localVideoTrack?.add(renderer)
        logger.log("media", .debug, "Start capture local video", nil, nil)
    }

    func stopCaptureLocalVideo() {
        guard let capturer = videoCapturer as? RTCCameraVideoCapturer else {
            logger.log("media", .debug, "Stop capture local: video capturer broken or not ready", nil, nil)
            return
        }
        capturer.stopCapture()
        logger.log("media", .debug, "Stop capture local video", nil, nil)
    }

    func renderRemoteVideo(to renderer: RTCVideoRenderer) {
        logger.log("media", .debug, "Start rendering remote video", nil, nil)
        remoteVideoTrack?.add(renderer)
    }

    func configureAudioSession(enabled _: Bool) {
        logger.log("media", .debug, "Configuring shared rtcAudioSession...", nil, nil)
        rtcAudioSession.lockForConfiguration()
        do {
            try rtcAudioSession.setCategory(AVAudioSession.Category.playAndRecord)
            try rtcAudioSession.setMode(AVAudioSession.Mode.voiceChat)
        } catch {
            logger.log("media", .debug, "Error changeing AVAudioSession category: \(error)", nil, nil)
        }
        rtcAudioSession.useManualAudio = true
        rtcAudioSession.isAudioEnabled = false
        rtcAudioSession.unlockForConfiguration()
        eventContinuation.yield(.audioSessionConfigured)
    }
}

// MARK: - Audio/Video control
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

    // Fallback to the default playing device: headphones/bluetooth/ear speaker
    func speakerOff() {
        Task {
            self.rtcAudioSession.lockForConfiguration()
            do {
                try self.rtcAudioSession.setCategory(AVAudioSession.Category.playAndRecord)
                try self.rtcAudioSession.overrideOutputAudioPort(.none)
            } catch {
                logger.log("media", .debug, "Error setting AVAudioSession category: \(error)", nil, nil)
            }
            self.rtcAudioSession.unlockForConfiguration()
            eventContinuation.yield(.speakerStateChanged(enabled: false))
        }
    }

    // Force speaker
    func speakerOn() {
        Task {
            self.rtcAudioSession.lockForConfiguration()
            do {
                try self.rtcAudioSession.setCategory(AVAudioSession.Category.playAndRecord)
                try self.rtcAudioSession.overrideOutputAudioPort(.speaker)
                try self.rtcAudioSession.setActive(true)
            } catch {
                logger.log("media", .debug, "Couldn't force audio to speaker: \(error)", nil, nil)
            }
            self.rtcAudioSession.unlockForConfiguration()
            eventContinuation.yield(.speakerStateChanged(enabled: true))
        }
    }

    private func setAudioEnabled(_ isEnabled: Bool) {
        setTrackEnabled(RTCAudioTrack.self, isEnabled: isEnabled)
    }

    private func setVideoEnabled(_ isEnabled: Bool) {
        setTrackEnabled(RTCVideoTrack.self, isEnabled: isEnabled)
    }

    private func setTrackEnabled<T: RTCMediaStreamTrack>(_: T.Type, isEnabled: Bool) {
        peerConnection?.transceivers
            .compactMap { $0.sender.track as? T }
            .forEach { $0.isEnabled = isEnabled }
    }
}

// MARK: - Peer connection delegate
final class PeerConnectionDelegate: NSObject, RTCPeerConnectionDelegate {
    let logger: LogSink
    weak var wrapper: WebRTCWrapper?

    init(wrapper: WebRTCWrapper, logger: LogSink) {
        self.logger = logger
        self.wrapper = wrapper
        super.init()
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCIceConnectionState) {
        logger.log("", .debug, "peer connection state changed", ["state": "\(state)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }

        // box.startAudioRouteMonitoring()
        // box.handleIceConnectionStateChanged(newState)
    }

    func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        logger.log("", .debug, "peer connection generates candidate", ["candidate": "\(candidate)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
        let dto = WebRTCWrapper.IceCandidateDTO.fromRTC(candidate)
        Task {
            await wrapper.localCandidateGenerated(candidate: dto)
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCSignalingState) {
        logger.log("", .debug, "peer signaling state changed", ["state": "\(state)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
    }

    func peerConnection(_: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        logger.log("", .debug, "peer connection did add stream", ["stream": "\(stream)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
        // box.handleRemoteMediaStream(stream)
    }

    func peerConnection(_: RTCPeerConnection, didRemove stream: RTCMediaStream) {
        logger.log("", .debug, "peer connection did remove stream", ["stream": "\(stream)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
    }

    func peerConnectionShouldNegotiate(_: RTCPeerConnection) {
        logger.log("", .debug, "peer connection 'should negotiate' received", nil, nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCIceGatheringState) {
        logger.log("", .debug, "peer gathering state changed", ["state": "\(state)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
    }

    func peerConnection(_: RTCPeerConnection, didRemove candidate: [RTCIceCandidate]) {
        logger.log("", .debug, "peer connection did remove candidate", ["candidate": "\(candidate)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
    }

    func peerConnection(_: RTCPeerConnection, didOpen channel: RTCDataChannel) {
        logger.log("", .debug, "peer connection did open channel", ["channel": "\(channel)"], nil)
        guard let wrapper else {
            logger.log("", .debug, "peer connection delegate not found!", nil, nil)
            return
        }
    }
}

// MARK: - DTOs
extension WebRTCWrapper {
    struct SdpDTO: Sendable {
        enum Kind: String, Sendable {
            case offer
            case answer
        }

        let kind: Kind
        let sdp: String

        static func fromRTC(_ descr: RTCSessionDescription) -> SdpDTO {
            SdpDTO(
                kind: descr.type == .offer ? .offer : .answer,
                sdp: descr.sdp
            )
        }

        func toRTC() -> RTCSessionDescription {
            let type: RTCSdpType = kind == .offer ? .offer : .answer
            return RTCSessionDescription(type: type, sdp: sdp)
        }
    }

    struct IceCandidateDTO: Sendable {
        let sdp: String
        let sdpMid: String?
        let sdpMLineIndex: Int32

        static func fromRTC(_ candidate: RTCIceCandidate) -> IceCandidateDTO {
            IceCandidateDTO(
                sdp: candidate.sdp,
                sdpMid: candidate.sdpMid,
                sdpMLineIndex: candidate.sdpMLineIndex
            )
        }

        func toRTC() -> RTCIceCandidate {
            RTCIceCandidate(sdp: sdp, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
        }
    }

    struct IceServerDTO: Codable, Hashable, Sendable {
        var urls: [String]
        var username: String?
        var credential: String?

        init(urls: [String], username: String? = nil, credential: String? = nil) {
            self.urls = urls
            self.username = username
            self.credential = credential
        }

        func toRTC() -> RTCIceServer {
            if let username, let credential {
                return RTCIceServer(urlStrings: urls, username: username, credential: credential)
            }
            return RTCIceServer(urlStrings: urls)
        }
    }
}

// MARK: - Events
extension WebRTCWrapper {
    enum SignalingResult {
        case applied
        case failed
    }

    enum Event: Sendable {
        case hasStarted
        case hasStopped
        case audioSessionConfigured
        case generatedOffer(WebRTCWrapper.SdpDTO)
        case generatedAnswer(WebRTCWrapper.SdpDTO)
        case remoteSdpApplied(SignalingResult)
        case remoteIceApplied(SignalingResult)
        case generatedLocalCandidate(WebRTCWrapper.IceCandidateDTO)
        case videoStateChanged(enabled: Bool)
        case audioStateChanged(enabled: Bool)
        case speakerStateChanged(enabled: Bool)
        // case localSdp(uuid: UUID, type: String, sdp: String)
        // case localIce(uuid: UUID, sdpMid: String, mLine: Int32, candidate: String)
        // case iceState(uuid: UUID, state: String)
        // case connectionState(uuid: UUID, state: String)
    }
}

// /** Represents the signaling state of the peer connection. */
// typedef NS_ENUM(NSInteger, RTCSignalingState) {
//   RTCSignalingStateStable,
//   RTCSignalingStateHaveLocalOffer,
//   RTCSignalingStateHaveLocalPrAnswer,
//   RTCSignalingStateHaveRemoteOffer,
//   RTCSignalingStateHaveRemotePrAnswer,
//   // Not an actual state, represents the total number of states.
//   RTCSignalingStateClosed,
// };
//
// /** Represents the ice connection state of the peer connection. */
// typedef NS_ENUM(NSInteger, RTCIceConnectionState) {
//   RTCIceConnectionStateNew,
//   RTCIceConnectionStateChecking,
//   RTCIceConnectionStateConnected,
//   RTCIceConnectionStateCompleted,
//   RTCIceConnectionStateFailed,
//   RTCIceConnectionStateDisconnected,
//   RTCIceConnectionStateClosed,
//   RTCIceConnectionStateCount,
// };
//
// /** Represents the combined ice+dtls connection state of the peer connection. */
// typedef NS_ENUM(NSInteger, RTCPeerConnectionState) {
//   RTCPeerConnectionStateNew,
//   RTCPeerConnectionStateConnecting,
//   RTCPeerConnectionStateConnected,
//   RTCPeerConnectionStateDisconnected,
//   RTCPeerConnectionStateFailed,
//   RTCPeerConnectionStateClosed,
// };
//
// /** Represents the ice gathering state of the peer connection. */
// typedef NS_ENUM(NSInteger, RTCIceGatheringState) {
//   RTCIceGatheringStateNew,
//   RTCIceGatheringStateGathering,
//   RTCIceGatheringStateComplete,
// };
//
// /** Represents the stats output level. */
// typedef NS_ENUM(NSInteger, RTCStatsOutputLevel) {
//   RTCStatsOutputLevelStandard,
//   RTCStatsOutputLevelDebug,
// };
