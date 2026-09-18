import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import WebRTC

struct WebRTCCallbackContext: Equatable {
    let session: CallSessionIdentity
    let generation: UUID

    func matches(_ current: Self?) -> Bool {
        self == current
    }
}

struct WebRTCCameraState {
    private(set) var position: AVCaptureDevice.Position = .front

    mutating func reset() {
        position = .front
    }

    mutating func toggle() {
        position = position == .front ? .back : .front
    }
}

final actor WebRTCWrapper {
    struct ICE: Equatable {
        let sdp: String
        let mid: String?
        let index: Int32

        init(_ candidate: RTCIceCandidate) {
            sdp = candidate.sdp
            mid = candidate.sdpMid
            index = candidate.sdpMLineIndex
        }

        init(sdp: String, mid: String?, index: Int32) {
            self.sdp = sdp
            self.mid = mid
            self.index = index
        }

        func makeCandidate() -> RTCIceCandidate {
            RTCIceCandidate(sdp: sdp, sdpMLineIndex: index, sdpMid: mid)
        }
    }

    enum ConnectionState {
        case connected
        case connecting
        case disconnected
        case failed
        case closed
        case other

        init(_ state: RTCPeerConnectionState) {
            switch state {
            case .connected: self = .connected
            case .connecting: self = .connecting
            case .disconnected: self = .disconnected
            case .failed: self = .failed
            case .closed: self = .closed
            default: self = .other
            }
        }
    }

    enum Event {
        case localDescription(CallSessionIdentity, XMPPCallDescriptionType, String)
        case localICE(CallSessionIdentity, ICE)
        case mediaState(CallSessionIdentity, XMPPCallMediaState)
        case failed(CallSessionIdentity, String)
        case localVideo(CallSessionIdentity, Bool)
        case remoteVideo(CallSessionIdentity, Bool)
        case muted(CallSessionIdentity, Bool)
        case speaker(CallSessionIdentity, Bool)
    }

    private let factory: RTCPeerConnectionFactory
    private let registry: VideoRendererRegistry
    private let stream: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private var connection: RTCPeerConnection?
    private var delegate: WebRTCPeerConnectionDelegate?
    private var callbackContext: WebRTCCallbackContext?
    private var session: CallSessionIdentity?
    private var remoteDescriptionApplied = false
    private var remoteICE: [ICE] = []
    private var localVideoTrack: RTCVideoTrack?
    private var remoteVideoTrack: RTCVideoTrack?
    private var capturer: RTCCameraVideoCapturer?
    private var cameraState = WebRTCCameraState()
    private var wantsVideo = false
    private var disconnectTask: Task<Void, Never>?
    private var hasEverConnected = false

    var events: AsyncStream<Event> {
        stream
    }

    init(registry: VideoRendererRegistry) {
        RTCInitializeSSL()
        let audio = RTCAudioSession.sharedInstance()
        audio.useManualAudio = true
        audio.lockForConfiguration()
        try? audio.setConfiguration(RTCAudioSessionConfiguration.webRTC())
        audio.isAudioEnabled = false
        audio.unlockForConfiguration()
        factory = RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
        self.registry = registry
        let stream = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        self.stream = stream.stream
        continuation = stream.continuation
    }

    func start(session: CallSessionIdentity, video: Bool, services: [XMPPCallExternalService]) async {
        await stop()
        self.session = session
        cameraState.reset()
        wantsVideo = video
        remoteDescriptionApplied = false
        remoteICE.removeAll()
        hasEverConnected = false

        let configuration = makeConfiguration(services)

        let constraints = RTCMediaConstraints(
            mandatoryConstraints: ["DtlsSrtpKeyAgreement": kRTCMediaConstraintsValueTrue],
            optionalConstraints: nil
        )
        let callbackContext = WebRTCCallbackContext(session: session, generation: UUID())
        let delegate = WebRTCPeerConnectionDelegate(
            wrapper: self,
            callbackContext: callbackContext
        )
        self.callbackContext = callbackContext
        guard let connection = factory.peerConnection(with: configuration, constraints: constraints, delegate: delegate)
        else {
            continuation.yield(.failed(session, "WebRTC peer connection creation failed"))
            return
        }

        self.delegate = delegate
        self.connection = connection
        addAudio(to: connection)
        if video {
            await addVideo(to: connection, session: session)
        }
        continuation.yield(.mediaState(session, .new))
    }

    func stop(session expected: CallSessionIdentity? = nil) async {
        if let expected, session != expected {
            return
        }

        disconnectTask?.cancel()
        disconnectTask = nil
        hasEverConnected = false
        let previousConnection = connection

        await stopCapture(report: false)
        await registry.clear()
        connection = nil
        delegate = nil
        callbackContext = nil
        session = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        capturer = nil
        remoteICE.removeAll()
        remoteDescriptionApplied = false
        previousConnection?.close()
    }

    func makeOffer(session: CallSessionIdentity) {
        guard self.session == session, let connection else { return }
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: offerConstraints(video: wantsVideo),
            optionalConstraints: nil
        )
        connection.offer(for: constraints) { [weak self] description, error in
            guard let self else { return }
            guard let description else {
                let message = error.map(String.init(describing:)) ?? "WebRTC offer creation failed"
                Task { await self.fail(session, message) }
                return
            }
            let sdp = description.sdp
            connection.setLocalDescription(description) { error in
                if let error {
                    let message = String(describing: error)
                    Task { await self.fail(session, message) }
                } else {
                    Task { await self.yield(session, .localDescription(session, .offer, sdp)) }
                }
            }
        }
    }

    func applyRemoteDescription(session: CallSessionIdentity, type: XMPPCallDescriptionType, sdp: String) {
        guard self.session == session, let connection else { return }
        let rtcType: RTCSdpType
        switch type {
        case .offer:
            rtcType = .offer

        case .answer:
            rtcType = .answer

        case .unknown:
            fail(session, "Unknown remote SDP type")
            return
        }

        connection.setRemoteDescription(RTCSessionDescription(type: rtcType, sdp: sdp)) { [weak self] error in
            guard let self else { return }
            if let error {
                let message = String(describing: error)
                Task { await self.fail(session, message) }
                return
            }
            Task {
                await self.remoteDescriptionDidApply(session)
                if type == .offer {
                    await self.makeAnswer(session: session)
                }
            }
        }
    }

    func addRemoteICE(session: CallSessionIdentity, ice: ICE) {
        guard self.session == session else { return }
        guard remoteDescriptionApplied else {
            remoteICE.append(ice)
            return
        }
        connection?.add(ice.makeCandidate()) { [weak self] error in
            guard let error, let self else { return }
            let message = String(describing: error)
            Task { await self.fail(session, message) }
        }
    }

    func updateICEServers(session expected: CallSessionIdentity, services: [XMPPCallExternalService]) -> Bool? {
        guard session == expected, let connection else { return nil }
        let configuration = connection.configuration
        configuration.iceServers = makeICEServers(services)
        return connection.setConfiguration(configuration)
    }

    func localCandidate(_ ice: ICE, callbackContext: WebRTCCallbackContext) {
        guard callbackContext.matches(self.callbackContext) else { return }
        continuation.yield(.localICE(callbackContext.session, ice))
    }

    func connectionChanged(_ state: ConnectionState, callbackContext: WebRTCCallbackContext) {
        guard callbackContext.matches(self.callbackContext) else { return }
        let session = callbackContext.session

        switch state {
        case .connected:
            hasEverConnected = true
            disconnectTask?.cancel()
            disconnectTask = nil
            continuation.yield(.mediaState(session, .connected))

        case .connecting:
            disconnectTask?.cancel()
            disconnectTask = nil
            continuation.yield(.mediaState(session, .checking))

        case .disconnected:
            continuation.yield(.mediaState(session, .disconnected))
            disconnectTask?.cancel()
            let grace: Duration = hasEverConnected ? .seconds(8) : .seconds(15)
            disconnectTask = Task { [weak self, callbackContext] in
                try? await Task.sleep(for: grace)
                guard !Task.isCancelled else { return }
                await self?.failIfCurrent(callbackContext)
            }

        case .failed:
            disconnectTask?.cancel()
            disconnectTask = nil
            continuation.yield(.mediaState(session, .failed))

        case .closed:
            disconnectTask?.cancel()
            disconnectTask = nil
            continuation.yield(.mediaState(session, .closed))

        case .other:
            break
        }
    }

    func refreshRemoteVideo(callbackContext: WebRTCCallbackContext) async {
        guard callbackContext.matches(self.callbackContext), let connection else { return }
        let session = callbackContext.session
        let track = connection.transceivers
            .first { $0.mediaType == .video }?
            .receiver
            .track as? RTCVideoTrack
        guard track !== remoteVideoTrack else { return }
        remoteVideoTrack = track
        await registry.setTrack(track.map(RTCVideoTrackBox.init), kind: .remote)
        guard callbackContext.matches(self.callbackContext) else { return }
        continuation.yield(.remoteVideo(session, track != nil))
    }

    func setMuted(_ muted: Bool) {
        connection?.transceivers
            .compactMap { $0.sender.track as? RTCAudioTrack }
            .forEach { $0.isEnabled = !muted }
        yieldCurrent { .muted($0, muted) }
    }

    func setSpeaker(_ enabled: Bool) {
        let audio = RTCAudioSession.sharedInstance()
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        do {
            try audio.overrideOutputAudioPort(enabled ? .speaker : .none)
            yieldCurrent { .speaker($0, enabled) }
        } catch {
            return
        }
    }

    func configureAudioSession(enabled: Bool) {
        let audio = RTCAudioSession.sharedInstance()
        let systemAudio = AVAudioSession.sharedInstance()
        audio.useManualAudio = true

        if enabled {
            audio.audioSessionDidActivate(systemAudio)
            audio.isAudioEnabled = true
        } else {
            audio.isAudioEnabled = false
            audio.audioSessionDidDeactivate(systemAudio)
        }
    }

    func setVideo(_ enabled: Bool) async {
        localVideoTrack?.isEnabled = enabled
        if enabled {
            await startCapture(position: cameraState.position)
        } else {
            await stopCapture(report: true)
        }
    }

    func switchCamera() async {
        cameraState.toggle()
        await stopCapture(report: false)
        await startCapture(position: cameraState.position)
    }
}

private extension WebRTCWrapper {
    func makeConfiguration(_ services: [XMPPCallExternalService]) -> RTCConfiguration {
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .balanced
        configuration.rtcpMuxPolicy = .negotiate
        configuration.continualGatheringPolicy = .gatherContinually
        configuration.iceServers = makeICEServers(services)
        return configuration
    }

    func makeICEServers(_ services: [XMPPCallExternalService]) -> [RTCIceServer] {
        var result: [RTCIceServer] = []
        result += services.compactMap { service in
            guard service.isUsable, !service.host.isEmpty else { return nil }
            let scheme: String
            switch service.type {
            case .stun:
                scheme = "stun"

            case .turn:
                scheme = "turn"

            case .unknown:
                return nil
            }

            let host = service.host.contains(":") && !service.host.hasPrefix("[")
                ? "[\(service.host)]"
                : service.host
            let port = service.port == 0 ? 3478 : service.port
            var url = "\(scheme):\(host):\(port)"
            if service.type == .turn {
                switch service.transport {
                case .udp:
                    url += "?transport=udp"

                case .tcp:
                    url += "?transport=tcp"

                case .unspecified, .unknown:
                    break
                }
            }

            if service.type == .turn || service.restricted {
                return RTCIceServer(
                    urlStrings: [url],
                    username: service.username ?? "",
                    credential: service.password ?? ""
                )
            }
            return RTCIceServer(urlStrings: [url])
        }
        result += [
            RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"]),
            RTCIceServer(urlStrings: ["stun:stun1.l.google.com:19302"]),
            RTCIceServer(urlStrings: ["stun:stun2.l.google.com:19302"]),
            RTCIceServer(urlStrings: ["stun:stun3.l.google.com:19302"]),
            RTCIceServer(urlStrings: ["stun:stun4.l.google.com:19302"]),
            RTCIceServer(urlStrings: ["stun:stun.cloudflare.com:3478"]),
            RTCIceServer(urlStrings: ["stun:stun.cloudflare.com:53"])
        ]
        return result
    }

    func addAudio(to connection: RTCPeerConnection) {
        let source = factory.audioSource(with: RTCMediaConstraints(
            mandatoryConstraints: nil,
            optionalConstraints: nil
        ))
        connection.add(factory.audioTrack(with: source, trackId: "audio"), streamIds: ["stream"])
    }

    func addVideo(to connection: RTCPeerConnection, session: CallSessionIdentity) async {
        let source = factory.videoSource()
        let capturer = RTCCameraVideoCapturer(delegate: source)
        let track = factory.videoTrack(with: source, trackId: "video")
        self.capturer = capturer
        localVideoTrack = track
        connection.add(track, streamIds: ["stream"])
        await registry.setTrack(RTCVideoTrackBox(track), kind: .local)
        continuation.yield(.localVideo(session, true))
        await startCapture(position: cameraState.position)
    }

    func startCapture(position: AVCaptureDevice.Position) async {
        guard let capturer, let session else { return }
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == position }) else {
            fail(session, "Requested camera is unavailable")
            return
        }
        guard let format = preferredFormat(for: device) else {
            fail(session, "Camera has no supported WebRTC format")
            return
        }
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        let fps = max(15, min(30, Int(maxFPS.rounded(.down))))

        await withCheckedContinuation { continuation in
            capturer.startCapture(with: device, format: format, fps: fps) { [weak self] error in
                if let error {
                    let message = String(describing: error)
                    Task { await self?.fail(session, message) }
                } else {
                    Task { await self?.yield(session, .localVideo(session, true)) }
                }
                continuation.resume()
            }
        }
    }

    func stopCapture(report: Bool) async {
        guard let capturer else { return }
        await withCheckedContinuation { continuation in
            capturer.stopCapture { continuation.resume() }
        }
        if report {
            yieldCurrent { .localVideo($0, false) }
        }
    }

    func preferredFormat(for device: AVCaptureDevice) -> AVCaptureDevice.Format? {
        let targetWidth: Int32 = 1280
        let targetHeight: Int32 = 720
        return RTCCameraVideoCapturer.supportedFormats(for: device).min { lhs, rhs in
            let left = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let right = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            let leftScore = abs(left.width - targetWidth) + abs(left.height - targetHeight)
            let rightScore = abs(right.width - targetWidth) + abs(right.height - targetHeight)
            return leftScore < rightScore
        }
    }

    func makeAnswer(session: CallSessionIdentity) {
        guard self.session == session, let connection else { return }
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: offerConstraints(video: wantsVideo),
            optionalConstraints: nil
        )
        connection.answer(for: constraints) { [weak self] description, error in
            guard let self else { return }
            guard let description else {
                let message = error.map(String.init(describing:)) ?? "WebRTC answer creation failed"
                Task { await self.fail(session, message) }
                return
            }
            let sdp = description.sdp
            connection.setLocalDescription(description) { error in
                if let error {
                    let message = String(describing: error)
                    Task { await self.fail(session, message) }
                } else {
                    Task { await self.yield(session, .localDescription(session, .answer, sdp)) }
                }
            }
        }
    }

    func remoteDescriptionDidApply(_ session: CallSessionIdentity) {
        guard self.session == session else { return }
        remoteDescriptionApplied = true
        let candidates = remoteICE
        remoteICE.removeAll()
        for ice in candidates {
            connection?.add(ice.makeCandidate()) { [weak self] error in
                guard let error, let self else { return }
                let message = String(describing: error)
                Task { await self.fail(session, message) }
            }
        }
    }

    func offerConstraints(video: Bool) -> [String: String] {
        [
            kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
            kRTCMediaConstraintsOfferToReceiveVideo: video
                ? kRTCMediaConstraintsValueTrue
                : kRTCMediaConstraintsValueFalse
        ]
    }

    func failIfCurrent(_ callbackContext: WebRTCCallbackContext) {
        guard callbackContext.matches(self.callbackContext) else { return }
        continuation.yield(.failed(callbackContext.session, "WebRTC connection timed out"))
    }

    func fail(_ session: CallSessionIdentity, _ message: String) {
        guard self.session == session else { return }
        continuation.yield(.failed(session, message))
    }

    func yield(_ session: CallSessionIdentity, _ event: Event) {
        guard self.session == session else { return }
        continuation.yield(event)
    }

    func yieldCurrent(_ make: (CallSessionIdentity) -> Event) {
        guard let session else { return }
        continuation.yield(make(session))
    }
}
