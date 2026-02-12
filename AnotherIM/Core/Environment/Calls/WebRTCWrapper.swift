import another_logger_swift
import Foundation
import WebRTC

// TODO:
// 1. make "forceRelay" parameter (it forced to false now)
// 2. make ICEServes as parameter (its only defaults now)
// 3. instead of swizzling screen rotation make true handling (see func create media senders)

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
        // createMediaSenders(audioOnly: !hasVideo)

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
    }

    func stop() {
        // stopCaptureLocalVideo()
        //
        // if let localRenderer, let videoTrack {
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
            // see https://bugs.chromium.org/p/webrtc/issues/detail?id=10006#c2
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
            let aClass: AnyClass! = object_getClass(videoCapturer)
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
        // box.stopAudioRouteMonitoring()
        // box.handleLocalIceCandidate(candidate)
    }

    // Keep empty stubs for the rest (WebRTC requires them).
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
    enum Event: Sendable {
        case generatedOffer(WebRTCWrapper.SdpDTO)
        // case localSdp(uuid: UUID, type: String, sdp: String)
        // case localIce(uuid: UUID, sdpMid: String, mLine: Int32, candidate: String)
        // case iceState(uuid: UUID, state: String)
        // case connectionState(uuid: UUID, state: String)
    }
}
