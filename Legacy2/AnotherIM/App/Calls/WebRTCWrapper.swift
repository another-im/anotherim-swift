import AVFoundation
@preconcurrency import WebRTC

final actor WebRTCWrapper {
    struct Ice {
        let sdp: String
        let mid: String?
        let index: Int32

        static func from(_ candidate: RTCIceCandidate) -> Ice {
            Ice(sdp: candidate.sdp, mid: candidate.sdpMid, index: candidate.sdpMLineIndex)
        }

        func rtc() -> RTCIceCandidate {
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

        static func from(_ state: RTCPeerConnectionState) -> ConnectionState {
            switch state {
            case .connected:
                return .connected

            case .connecting:
                return .connecting

            case .disconnected:
                return .disconnected

            case .failed:
                return .failed

            case .closed:
                return .closed

            default:
                return .other
            }
        }
    }

    enum Event {
        case localOffer(CallSessionIdentity, String)
        case localAnswer(CallSessionIdentity, String)
        case localIce(CallSessionIdentity, Ice)
        case connected(CallSessionIdentity)
        case failed(CallSessionIdentity)
        case localVideo(CallSessionIdentity, Bool)
        case remoteVideo(CallSessionIdentity, Bool)
        case muted(CallSessionIdentity, Bool)
        case speaker(CallSessionIdentity, Bool)
    }

    private let factory: RTCPeerConnectionFactory
    private let stream: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private var connection: RTCPeerConnection?
    private var delegate: WebRTCPeerConnectionDelegate?
    private var session: CallSessionIdentity?
    private var remoteDescriptionApplied = false
    private var remoteIce: [Ice] = []
    private var localVideoTrack: RTCVideoTrack?
    private var remoteVideoTrack: RTCVideoTrack?
    private var capturer: RTCCameraVideoCapturer?
    private var cameraPosition: AVCaptureDevice.Position = .front
    private var wantsVideo = false
    private var disconnectTask: Task<Void, Never>?
    private var hasEverConnected = false

    var events: AsyncStream<Event> {
        stream
    }

    init() {
        RTCInitializeSSL()
        let encoder = RTCDefaultVideoEncoderFactory()
        let decoder = RTCDefaultVideoDecoderFactory()
        factory = RTCPeerConnectionFactory(encoderFactory: encoder, decoderFactory: decoder)
        let stream = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        self.stream = stream.stream
        continuation = stream.continuation
    }

    func start(session: CallSessionIdentity, video: Bool) {
        stop()
        self.session = session
        wantsVideo = video
        remoteDescriptionApplied = false
        remoteIce.removeAll()
        disconnectTask?.cancel()
        disconnectTask = nil
        hasEverConnected = false

        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.iceServers = [RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"])]
        let constraints = RTCMediaConstraints(mandatoryConstraints: ["DtlsSrtpKeyAgreement": kRTCMediaConstraintsValueTrue], optionalConstraints: nil)
        let delegate = WebRTCPeerConnectionDelegate(wrapper: self)
        let connection = factory.peerConnection(with: config, constraints: constraints, delegate: delegate)
        self.delegate = delegate
        self.connection = connection
        addAudio()

        if video {
            addVideo(session: session)
        }
    }

    func stop(session: CallSessionIdentity? = nil) {
        if let session, self.session != session {
            return
        }

        disconnectTask?.cancel()
        disconnectTask = nil
        hasEverConnected = false
        let currentConnection = connection

        stopCapture()
        detachRenderers()
        connection = nil
        delegate = nil
        self.session = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        remoteIce.removeAll()
        remoteDescriptionApplied = false
        currentConnection?.close()
    }

    func makeOffer(session: CallSessionIdentity) {
        guard self.session == session, let connection else { return }
        let constraints = RTCMediaConstraints(mandatoryConstraints: offerConstraints(video: wantsVideo), optionalConstraints: nil)
        connection.offer(for: constraints) { [weak self] description, _ in
            guard let self, let description else { return }
            let sdp = description.sdp
            connection.setLocalDescription(description) { _ in
                Task {
                    await self.yield(session: session, .localOffer(session, sdp))
                }
            }
        }
    }

    func applyOffer(session: CallSessionIdentity, sdp: String) {
        guard self.session == session, let connection else { return }
        let description = RTCSessionDescription(type: .offer, sdp: sdp)
        connection.setRemoteDescription(description) { [weak self] _ in
            Task {
                await self?.remoteDescriptionDidApply(session)
                await self?.makeAnswer(session: session)
            }
        }
    }

    func applyAnswer(session: CallSessionIdentity, sdp: String) {
        guard self.session == session, let connection else { return }
        let description = RTCSessionDescription(type: .answer, sdp: sdp)
        connection.setRemoteDescription(description) { [weak self] _ in
            Task {
                await self?.remoteDescriptionDidApply(session)
            }
        }
    }

    func addRemoteIce(session: CallSessionIdentity, ice: Ice) {
        guard self.session == session else { return }
        guard remoteDescriptionApplied else {
            remoteIce.append(ice)
            return
        }
        connection?.add(ice.rtc()) { _ in }
    }

    func localCandidate(_ ice: Ice) {
        guard let session else { return }
        continuation.yield(.localIce(session, ice))
    }

    func connectionChanged(_ state: ConnectionState) {
        guard let session else { return }

        switch state {
        case .connected:
            hasEverConnected = true
            disconnectTask?.cancel()
            disconnectTask = nil
            continuation.yield(.connected(session))

        case .connecting:
            disconnectTask?.cancel()
            disconnectTask = nil

        case .disconnected:
            disconnectTask?.cancel()
            let grace: Duration = hasEverConnected ? .seconds(8) : .seconds(15)
            disconnectTask = Task { [weak self, session] in
                try? await Task.sleep(for: grace)
                guard Task.isCancelled == false else { return }
                await self?.failIfCurrent(session)
            }

        case .failed:
            disconnectTask?.cancel()
            disconnectTask = nil
            continuation.yield(.failed(session))

        case .closed, .other:
            disconnectTask?.cancel()
            disconnectTask = nil
        }
    }

    func refreshRemoteVideo() {
        guard let connection, let session else { return }
        let track = connection.transceivers
            .first { $0.mediaType == .video }?
            .receiver
            .track as? RTCVideoTrack

        guard track !== remoteVideoTrack else { return }
        remoteVideoTrack = track
        continuation.yield(.remoteVideo(session, track != nil))
    }

    func attachLocalRenderer() {
        guard let track = localVideoTrack else { return }
        let box = Box(track)
        Task { @MainActor in
            guard let view = VideoRenderRegistry.local else { return }
            box.value.add(view)
        }
    }

    func attachRemoteRenderer() {
        guard let track = remoteVideoTrack else { return }
        let box = Box(track)
        Task { @MainActor in
            guard let view = VideoRenderRegistry.remote else { return }
            box.value.add(view)
        }
    }

    func setMuted(_ muted: Bool) {
        connection?.transceivers
            .compactMap { $0.sender.track as? RTCAudioTrack }
            .forEach { $0.isEnabled = !muted }
        yieldCurrent { .muted($0, muted) }
    }

    func setSpeaker(_ enabled: Bool) {
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try? session.setCategory(.playAndRecord)
        try? session.overrideOutputAudioPort(enabled ? .speaker : .none)
        try? session.setActive(true)
        yieldCurrent { .speaker($0, enabled) }
    }

    func configureAudioSession(enabled: Bool) {
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try? session.setCategory(.playAndRecord)
        try? session.setMode(.voiceChat)
        try? session.setActive(enabled)
        session.useManualAudio = false
        session.isAudioEnabled = enabled
    }

    func setVideo(_ enabled: Bool) {
        if enabled {
            startCapture(position: cameraPosition)
        } else {
            stopCapture()
        }
    }

    func switchCamera() {
        cameraPosition = cameraPosition == .front ? .back : .front
        startCapture(position: cameraPosition)
    }
}

private extension WebRTCWrapper {
    final class Box<Value>: @unchecked Sendable {
        let value: Value

        init(_ value: Value) {
            self.value = value
        }
    }

    func detachRenderers() {
        let localTrack = localVideoTrack.map(Box.init)
        let remoteTrack = remoteVideoTrack.map(Box.init)

        Task { @MainActor in
            if let view = VideoRenderRegistry.local {
                localTrack?.value.remove(view)
            }

            if let view = VideoRenderRegistry.remote {
                remoteTrack?.value.remove(view)
            }
        }
    }

    func addAudio() {
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
        let source = factory.audioSource(with: constraints)
        let track = factory.audioTrack(with: source, trackId: "audio")
        connection?.add(track, streamIds: ["stream"])
    }

    func addVideo(session: CallSessionIdentity) {
        let source = factory.videoSource()
        let capturer = RTCCameraVideoCapturer(delegate: source)
        let track = factory.videoTrack(with: source, trackId: "video")
        localVideoTrack = track
        self.capturer = capturer
        connection?.add(track, streamIds: ["stream"])
        startCapture(position: .front)
        continuation.yield(.localVideo(session, true))
    }

    func startCapture(position: AVCaptureDevice.Position) {
        guard let capturer, let session else { return }
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == position }) else { return }
        guard let format = RTCCameraVideoCapturer.supportedFormats(for: device).last else { return }
        let fps = format.videoSupportedFrameRateRanges.first?.maxFrameRate ?? 30

        capturer.startCapture(with: device, format: format, fps: Int(fps)) { [weak self] error in
            guard error == nil else { return }
            Task {
                await self?.yield(session: session, .localVideo(session, true))
            }
        }
    }

    func stopCapture() {
        capturer?.stopCapture {}
        yieldCurrent { .localVideo($0, false) }
    }

    func makeAnswer(session: CallSessionIdentity) {
        guard self.session == session, let connection else { return }
        let constraints = RTCMediaConstraints(mandatoryConstraints: offerConstraints(video: wantsVideo), optionalConstraints: nil)
        connection.answer(for: constraints) { [weak self] description, _ in
            guard let self, let description else { return }
            let sdp = description.sdp
            connection.setLocalDescription(description) { _ in
                Task {
                    await self.yield(session: session, .localAnswer(session, sdp))
                }
            }
        }
    }

    func remoteDescriptionDidApply(_ session: CallSessionIdentity) {
        guard self.session == session else { return }
        remoteDescriptionApplied = true
        let candidates = remoteIce
        remoteIce.removeAll()
        for ice in candidates {
            connection?.add(ice.rtc()) { _ in }
        }
    }

    func offerConstraints(video: Bool) -> [String: String] {
        [
            kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
            kRTCMediaConstraintsOfferToReceiveVideo: video ? kRTCMediaConstraintsValueTrue : kRTCMediaConstraintsValueFalse
        ]
    }

    func failIfCurrent(_ session: CallSessionIdentity) {
        guard self.session == session else { return }
        continuation.yield(.failed(session))
    }

    func yield(session: CallSessionIdentity, _ event: Event) {
        guard self.session == session else { return }
        continuation.yield(event)
    }

    func yieldCurrent(_ make: (CallSessionIdentity) -> Event) {
        guard let session else { return }
        continuation.yield(make(session))
    }
}
