import AVFoundation
import CoreMedia
import Foundation
@preconcurrency import WebRTC

/// Which connection a delegate callback is for, and which incarnation of it.
struct WebRTCCallbackContext: Equatable, Sendable {
    let pc: String
    let generation: UUID
}

struct WebRTCCameraState {
    private(set) var position: AVCaptureDevice.Position = .front

    mutating func reset() {
        position = .front
    }

    mutating func toggle() {
        position = position == .front ? .back : .front
    }

    static func mirrors(_ position: AVCaptureDevice.Position) -> Bool {
        position != .back
    }
}

struct WebRTCFailure: Error, CustomStringConvertible {
    let reason: String

    init(_ reason: String) {
        self.reason = reason
    }

    var description: String {
        reason
    }
}

/// The app's half of Tacky's `host` media backend (media_host.tcl): one
/// `RTCPeerConnection` per `pc` handle the backend names, driven by the
/// `media HostCommand`s `CallsModel` forwards, answering with the events
/// the backend expects -- `localDescription {sdp, sdpType}`, `iceCandidate
/// {candidate, mid}`, `gatheringState {state}`, `connectionState {state}`,
/// `track {track, kind, mid}`, `error {op, reason, fatal}` -- as
/// `Event.host`, which the model sends as `media host_event`.
///
/// Handles: the backend names the tracks it adds (`addTrack {track}`), and
/// those handles are what `attachAudio` / `attachVideoSender` /
/// `attachVideoReceiver` refer to; the tracks the peer adds are named here
/// (`remote:<mid>`) and reported with a `track` event. Commands are fire
/// and forget; nothing is awaited by the backend.
final actor WebRTCWrapper {
    enum Event: Sendable {
        /// An answer for the backend: `api.mediaHostEvent(pc:type:fields:)`.
        case host(pc: String, type: String, fields: TackyArgs)
        /// The self-view exists and captures (or stopped).
        case localVideo(pc: String, available: Bool)
        /// The camera that captures now: the self-view is a mirror unless it is the back one (a Mac's is unspecified).
        case camera(pc: String, mirrored: Bool)
        /// The peer's video track is rendering (or went).
        case remoteVideo(pc: String, available: Bool)
        /// For the log alone: which ICE pair the connection runs on.
        case diagnostic(pc: String, message: String, fields: [String: String])
    }

    fileprivate final class Peer {
        let handle: String
        let context: WebRTCCallbackContext
        let connection: RTCPeerConnection
        let delegate: WebRTCPeerConnectionDelegate
        /// The backend's track handle → the transceiver `addTrack` made for it.
        var transceivers: [String: RTCRtpTransceiver] = [:]
        /// mid → the handle this side reported the peer's track under.
        var remoteHandles: [String: String] = [:]
        var remoteDescriptionApplied = false
        var pendingCandidates: [(candidate: String, mid: String)] = []
        var localAudioTrack: RTCAudioTrack?
        var localVideoTrack: RTCVideoTrack?
        var capturer: RTCCameraVideoCapturer?
        var cameraOn = false
        var remoteVideoTrack: RTCVideoTrack?

        init(handle: String, context: WebRTCCallbackContext, connection: RTCPeerConnection, delegate: WebRTCPeerConnectionDelegate) {
            self.handle = handle
            self.context = context
            self.connection = connection
            self.delegate = delegate
        }
    }

    private let factory: RTCPeerConnectionFactory
    private let registry: VideoRendererRegistry
    private let stream: AsyncStream<Event>
    private let continuation: AsyncStream<Event>.Continuation
    private var peers: [String: Peer] = [:]
    private var muted = false
    private var cameraState = WebRTCCameraState()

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

    var hasPeers: Bool {
        !peers.isEmpty
    }

    // MARK: - Commands from the backend

    func handle(_ command: MediaHostCommand) async {
        switch command.op {
        case "createPeer":
            await createPeer(command)

        case "closePeer":
            await closePeer(command.pc)

        case "close":
            await closeAll()

        case "addTrack":
            addTrack(command)

        case "setLocalDescription":
            await setLocalDescription(command)

        case "setRemoteDescription":
            await setRemoteDescription(command)

        case "addRemoteCandidate":
            await addRemoteCandidate(command)

        case "attachAudio":
            attachAudio(command)

        case "attachVideoSender":
            await attachVideoSender(command)

        case "attachVideoReceiver":
            await attachVideoReceiver(command)

        case "setVideoEnabled":
            await setVideoEnabled(command)

        default:
            // Devices, volumes and cameras: this backend declares none
            // (`Capabilities` in media_host.tcl), so nothing asks for them.
            break
        }
    }

    /// Close every connection: the call is over, or the model stops.
    func closeAll() async {
        for handle in Array(peers.keys) {
            await closePeer(handle)
        }
    }

    // MARK: - The app's own controls

    func setMuted(_ muted: Bool) {
        self.muted = muted
        for peer in peers.values {
            peer.localAudioTrack?.isEnabled = !muted
        }
    }

    /// Route the output to the loudspeaker (or back to the receiver).
    func setSpeaker(_ enabled: Bool) -> Bool {
        let audio = RTCAudioSession.sharedInstance()
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        do {
            try audio.overrideOutputAudioPort(enabled ? .speaker : .none)
            return true
        } catch {
            return false
        }
    }

    /// CallKit activated (or deactivated) the audio session.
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

    /// A call CallKit does not know about (its transaction failed) still
    /// needs an active audio session.
    func setAudioActiveWithoutCallKit(_ active: Bool) {
        let audio = RTCAudioSession.sharedInstance()
        audio.lockForConfiguration()
        defer { audio.unlockForConfiguration() }
        if active {
            do {
                try audio.setActive(true)
            } catch {
                return
            }
            audio.isAudioEnabled = true
        } else {
            audio.isAudioEnabled = false
            try? audio.setActive(false)
        }
    }

    func switchCamera() async {
        cameraState.toggle()
        for peer in peers.values where peer.capturer != nil && peer.cameraOn {
            await stopCapture(peer)
            await startCapture(peer)
        }
    }

    // MARK: - Delegate callbacks

    func localCandidate(sdp: String, mid: String, context: WebRTCCallbackContext) {
        guard peer(for: context) != nil else { return }
        emitHost(context.pc, "iceCandidate", ["candidate": .string(sdp), "mid": .string(mid)])
    }

    func connectionChanged(_ state: String, context: WebRTCCallbackContext) async {
        guard let peer = peer(for: context) else { return }
        emitHost(context.pc, "connectionState", ["state": .string(state)])
        guard ["connected", "disconnected", "failed"].contains(state) else { return }
        var fields = await selectedPair(peer.connection)
        fields["state"] = state
        continuation.yield(.diagnostic(pc: context.pc, message: "ice path", fields: fields))
    }

    /// The candidate pair the ICE transport has selected, as its two ends
    /// (type, protocol, address:port, network), or `pair: none` (BUG_84: no
    /// log said which path a call took, nor which one went away).
    func selectedPair(_ connection: RTCPeerConnection) async -> [String: String] {
        await withCheckedContinuation { done in
            connection.statistics { report in
                let stats = report.statistics
                let transport = stats.values.first { $0.type == "transport" }
                guard let pairID = transport?.values["selectedCandidatePairId"] as? String,
                      let pair = stats[pairID] else {
                    done.resume(returning: ["pair": "none"])
                    return
                }
                func end(_ key: String) -> String {
                    guard let id = pair.values[key] as? String, let candidate = stats[id] else { return "?" }
                    let value = { (name: String) in candidate.values[name].map { "\($0)" } ?? "?" }
                    let address = candidate.values["address"] ?? candidate.values["ip"]
                    return "\(value("candidateType")) \(value("protocol")) \(address.map { "\($0)" } ?? "?"):\(value("port")) \(value("networkType"))"
                }
                done.resume(returning: [
                    "local": end("localCandidateId"),
                    "remote": end("remoteCandidateId"),
                    "pair": pair.values["state"].map { "\($0)" } ?? "?"
                ])
            }
        }
    }

    func gatheringChanged(_ state: String, context: WebRTCCallbackContext) {
        guard peer(for: context) != nil else { return }
        emitHost(context.pc, "gatheringState", ["state": .string(state)])
    }

    func remoteTrackAppeared(_ box: RTCTransceiverBox, context: WebRTCCallbackContext) async {
        guard let peer = peer(for: context) else { return }
        await reportRemoteTrack(box.value, peer: peer)
    }

    func remoteReceiverAdded(_ box: RTCReceiverBox, context: WebRTCCallbackContext) async {
        guard let peer = peer(for: context) else { return }
        let receiverID = box.value.receiverId
        guard let transceiver = peer.connection.transceivers.first(where: { $0.receiver.receiverId == receiverID }) else {
            return
        }
        await reportRemoteTrack(transceiver, peer: peer)
    }

    func remoteReceiverRemoved(_ box: RTCReceiverBox, context: WebRTCCallbackContext) async {
        guard let peer = peer(for: context) else { return }
        guard let track = box.value.track as? RTCVideoTrack, track === peer.remoteVideoTrack else { return }
        peer.remoteVideoTrack = nil
        await registry.setTrack(nil, kind: .remote)
        continuation.yield(.remoteVideo(pc: peer.handle, available: false))
    }

    // MARK: - Names on the wire

    nonisolated static func connectionStateName(_ state: RTCPeerConnectionState) -> String {
        switch state {
        case .new: "new"
        case .connecting: "connecting"
        case .connected: "connected"
        case .disconnected: "disconnected"
        case .failed: "failed"
        case .closed: "closed"
        @unknown default: "new"
        }
    }

    nonisolated static func gatheringStateName(_ state: RTCIceGatheringState) -> String {
        switch state {
        case .new: "new"
        case .gathering: "gathering"
        case .complete: "complete"
        @unknown default: "new"
        }
    }
}

// MARK: - The commands, one by one
private extension WebRTCWrapper {
    func createPeer(_ command: MediaHostCommand) async {
        // a call starts on the front camera, whichever the last one ended on
        if peers.isEmpty { cameraState.reset() }
        if peers[command.pc] != nil {
            await closePeer(command.pc)
        }
        let servers = ICEServerSpec.parse(command.args["iceServers"])
        let configuration = Self.makeConfiguration(servers, relayOnly: command.relayOnly)
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: ["DtlsSrtpKeyAgreement": kRTCMediaConstraintsValueTrue],
            optionalConstraints: nil
        )
        let context = WebRTCCallbackContext(pc: command.pc, generation: UUID())
        let delegate = WebRTCPeerConnectionDelegate(wrapper: self, context: context)
        guard let connection = factory.peerConnection(with: configuration, constraints: constraints, delegate: delegate) else {
            emitError(command.pc, op: "createPeer", reason: "WebRTC peer connection creation failed", fatal: true)
            return
        }
        peers[command.pc] = Peer(handle: command.pc, context: context, connection: connection, delegate: delegate)
    }

    func closePeer(_ handle: String) async {
        guard let peer = peers.removeValue(forKey: handle) else { return }
        await stopCapture(peer)
        if peer.localVideoTrack != nil {
            await registry.setTrack(nil, kind: .local)
            continuation.yield(.localVideo(pc: handle, available: false))
        }
        if peer.remoteVideoTrack != nil {
            await registry.setTrack(nil, kind: .remote)
            continuation.yield(.remoteVideo(pc: handle, available: false))
        }
        peer.localVideoTrack = nil
        peer.localAudioTrack = nil
        peer.remoteVideoTrack = nil
        peer.capturer = nil
        peer.transceivers.removeAll()
        peer.connection.close()
    }

    /// `addTrack {track, kind, direction}`: a transceiver the backend's
    /// handle names; its media is attached by the `attach*` commands.
    func addTrack(_ command: MediaHostCommand) {
        guard let peer = peers[command.pc] else { return }
        let kind = command.args["kind"].stringValue
        let mediaType: RTCRtpMediaType = kind == "video" ? .video : .audio
        let transceiverInit = RTCRtpTransceiverInit()
        transceiverInit.direction = Self.direction(command.args["direction"].stringValue)
        transceiverInit.streamIds = ["stream"]
        guard let transceiver = peer.connection.addTransceiver(of: mediaType, init: transceiverInit) else {
            emitError(command.pc, op: "addTrack", reason: "could not add a \(kind) transceiver", fatal: true)
            return
        }
        peer.transceivers[command.track] = transceiver
    }

    /// `setLocalDescription {sdpType}`: create the offer or the answer, apply
    /// it, and report it. No type means "whatever fits": an offer while no
    /// remote description is set, an answer once one is.
    func setLocalDescription(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        let wantsAnswer: Bool
        switch command.sdpType {
        case "answer":
            wantsAnswer = true

        case "offer":
            wantsAnswer = false

        default:
            wantsAnswer = peer.remoteDescriptionApplied && peer.connection.remoteDescription?.type == .offer
        }
        // The backend's own ICE restart (calls.tcl RestartIce): the offer
        // goes out under new credentials.
        if !wantsAnswer, command.args["iceRestart"].boolValue {
            peer.connection.restartIce()
        }
        let constraints = RTCMediaConstraints(
            mandatoryConstraints: [
                kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
                kRTCMediaConstraintsOfferToReceiveVideo: peer.wantsVideo ? kRTCMediaConstraintsValueTrue : kRTCMediaConstraintsValueFalse
            ],
            optionalConstraints: nil
        )
        do {
            let description = wantsAnswer
                ? try await createAnswer(peer.connection, constraints: constraints)
                : try await createOffer(peer.connection, constraints: constraints)
            try await applyLocalDescription(peer.connection, type: description.type, sdp: description.sdp)
            guard peers[command.pc] === peer else { return }
            let sdp = peer.connection.localDescription?.sdp ?? description.sdp
            let typeName = wantsAnswer ? "answer" : "offer"
            emitHost(command.pc, "localDescription", ["sdp": .string(sdp), "sdpType": .string(typeName)])
        } catch {
            emitError(command.pc, op: "setLocalDescription", reason: String(describing: error), fatal: true)
        }
    }

    /// `setRemoteDescription {sdp, sdpType}`: apply the peer's offer or
    /// answer, then the candidates that arrived before it. An offer's
    /// transceivers are opened for sending too, so the camera or the
    /// microphone attached later needs no renegotiation.
    func setRemoteDescription(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        let type: RTCSdpType
        switch command.sdpType {
        case "offer":
            type = .offer

        case "answer":
            type = .answer

        case "pranswer":
            type = .prAnswer

        default:
            emitError(command.pc, op: "setRemoteDescription", reason: "unknown sdpType \(command.sdpType)", fatal: false, extra: ["sdpType": .string(command.sdpType)])
            return
        }
        do {
            try await applyRemoteDescription(peer.connection, type: type, sdp: command.sdp)
        } catch {
            emitError(
                command.pc,
                op: "setRemoteDescription",
                reason: String(describing: error),
                fatal: type == .offer,
                extra: ["sdpType": .string(command.sdpType)]
            )
            return
        }
        guard peers[command.pc] === peer else { return }
        peer.remoteDescriptionApplied = true
        if type == .offer {
            for transceiver in peer.connection.transceivers where transceiver.direction != .sendRecv {
                transceiver.setDirection(.sendRecv, error: nil)
            }
        }
        let queued = peer.pendingCandidates
        peer.pendingCandidates.removeAll()
        for entry in queued {
            await addCandidate(entry.candidate, mid: entry.mid, peer: peer)
        }
    }

    /// `addRemoteCandidate {candidate, mid}`: queued until the remote
    /// description is in; a refused one is reported and skipped.
    func addRemoteCandidate(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        let candidate = command.args["candidate"].stringValue
        let mid = command.args["mid"].stringValue
        guard !candidate.isEmpty else { return }
        guard peer.remoteDescriptionApplied else {
            peer.pendingCandidates.append((candidate, mid))
            return
        }
        await addCandidate(candidate, mid: mid, peer: peer)
    }

    func addCandidate(_ candidate: String, mid: String, peer: Peer) async {
        let index = peer.connection.transceivers.firstIndex { $0.mid == mid }
        let ice = RTCIceCandidate(sdp: candidate, sdpMLineIndex: Int32(index ?? 0), sdpMid: mid.isEmpty ? nil : mid)
        do {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                peer.connection.add(ice) { error in
                    if let error {
                        continuation.resume(throwing: error)
                    } else {
                        continuation.resume()
                    }
                }
            }
        } catch {
            emitError(peer.handle, op: "addRemoteCandidate", reason: String(describing: error), fatal: false)
        }
    }

    /// `attachAudio {track}`: the microphone onto that transceiver's sender.
    func attachAudio(_ command: MediaHostCommand) {
        guard let peer = peers[command.pc] else { return }
        guard let transceiver = transceiver(for: command.track, kind: .audio, peer: peer) else {
            emitError(command.pc, op: "attachAudio", reason: "no audio transceiver for \(command.track)", fatal: true)
            return
        }
        // one microphone for every leg of a group call (media_host.tcl `sharedCapture`)
        let track: RTCAudioTrack
        if let existing = peer.localAudioTrack ?? peers.values.lazy.compactMap(\.localAudioTrack).first {
            track = existing
        } else {
            let source = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
            track = factory.audioTrack(with: source, trackId: "audio-\(UUID().uuidString)")
        }
        peer.localAudioTrack = track
        track.isEnabled = !muted
        transceiver.sender.track = track
        transceiver.setDirection(.sendRecv, error: nil)
    }

    /// `attachVideoSender {track}`: the camera onto that transceiver's
    /// sender, plus the self-view.
    func attachVideoSender(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        guard let transceiver = transceiver(for: command.track, kind: .video, peer: peer) else {
            emitError(command.pc, op: "attachVideoSender", reason: "no video transceiver for \(command.track)", fatal: false)
            return
        }
        // the camera runs for one leg only: another leg of a group call goes without our video, as
        // media_host.tcl asks of an app that cannot share it
        if peer.localVideoTrack == nil, peers.values.contains(where: { $0 !== peer && $0.capturer != nil }) {
            emitError(command.pc, op: "attachVideoSender", reason: "the camera is in use by another leg", fatal: false)
            return
        }
        let track: RTCVideoTrack
        if let existing = peer.localVideoTrack {
            track = existing
        } else {
            let source = factory.videoSource()
            peer.capturer = RTCCameraVideoCapturer(delegate: source)
            track = factory.videoTrack(with: source, trackId: "video-\(UUID().uuidString)")
            peer.localVideoTrack = track
        }
        transceiver.sender.track = track
        transceiver.setDirection(.sendRecv, error: nil)
        peer.cameraOn = true
        track.isEnabled = true
        await registry.setTrack(RTCVideoTrackBox(track), kind: .local)
        await startCapture(peer)
    }

    /// `attachVideoReceiver {track}`: render the peer's video from that
    /// transceiver when it already carries a track; otherwise the delegate
    /// installs it when the track starts.
    func attachVideoReceiver(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        guard let transceiver = transceiver(for: command.track, kind: .video, peer: peer) else {
            emitError(command.pc, op: "attachVideoReceiver", reason: "no video transceiver for \(command.track)", fatal: false)
            return
        }
        if let track = transceiver.receiver.track as? RTCVideoTrack {
            await installRemoteVideo(track, peer: peer)
        }
    }

    /// `setVideoEnabled {on}`: the camera on or off, the track staying negotiated.
    func setVideoEnabled(_ command: MediaHostCommand) async {
        guard let peer = peers[command.pc] else { return }
        let on = command.args["on"].boolValue
        peer.cameraOn = on
        peer.localVideoTrack?.isEnabled = on
        if on {
            await startCapture(peer)
        } else {
            await stopCapture(peer)
            continuation.yield(.localVideo(pc: peer.handle, available: false))
        }
    }
}

// MARK: - Configuration
extension WebRTCWrapper {
    /// The peer's configuration: the servers createPeer listed and, under
    /// the installation's `ice_relay_only` (libtacky 1.2.13, createPeer's
    /// `relayOnly`), the ICE transport policy relay, so only TURN-relayed
    /// candidates are gathered and sent and the peer learns no address of
    /// this device.
    nonisolated static func makeConfiguration(_ servers: [ICEServerSpec], relayOnly: Bool) -> RTCConfiguration {
        let configuration = RTCConfiguration()
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .balanced
        configuration.rtcpMuxPolicy = .negotiate
        configuration.continualGatheringPolicy = .gatherContinually
        configuration.iceTransportPolicy = relayOnly ? .relay : .all
        configuration.iceServers = makeICEServers(servers, relayOnly: relayOnly)
        return configuration
    }

    /// The server's list (XEP-0215, as the backend fetched it); public STUN
    /// only when it advertised none, so a call still leaves the LAN. Not
    /// under relay only: STUN finds the address that is to stay hidden, and
    /// the backend then lists TURN services alone.
    nonisolated static func makeICEServers(_ servers: [ICEServerSpec], relayOnly: Bool) -> [RTCIceServer] {
        var result: [RTCIceServer] = servers.map { server in
            if server.username.isEmpty, server.credential.isEmpty {
                return RTCIceServer(urlStrings: [server.url])
            }
            return RTCIceServer(urlStrings: [server.url], username: server.username, credential: server.credential)
        }
        if result.isEmpty, !relayOnly {
            result = [
                RTCIceServer(urlStrings: ["stun:stun.l.google.com:19302"]),
                RTCIceServer(urlStrings: ["stun:stun.cloudflare.com:3478"])
            ]
        }
        return result
    }
}

// MARK: - Internals
private extension WebRTCWrapper {
    func peer(for context: WebRTCCallbackContext) -> Peer? {
        guard let peer = peers[context.pc], peer.context == context else { return nil }
        return peer
    }

    /// The transceiver a handle names: one `addTrack` made, one the peer's
    /// reported track came on, or the first of that kind.
    func transceiver(for handle: String, kind: RTCRtpMediaType, peer: Peer) -> RTCRtpTransceiver? {
        if let transceiver = peer.transceivers[handle] {
            return transceiver
        }
        if let mid = peer.remoteHandles.first(where: { $0.value == handle })?.key,
           let transceiver = peer.connection.transceivers.first(where: { $0.mid == mid }) {
            return transceiver
        }
        return peer.connection.transceivers.first { $0.mediaType == kind }
    }

    func reportRemoteTrack(_ transceiver: RTCRtpTransceiver, peer: Peer) async {
        let mid = transceiver.mid
        guard let track = transceiver.receiver.track else { return }
        if peer.remoteHandles[mid] == nil {
            let handle = "remote:\(mid.isEmpty ? track.trackId : mid)"
            peer.remoteHandles[mid] = handle
            emitHost(peer.handle, "track", ["track": .string(handle), "kind": .string(track.kind), "mid": .string(mid)])
        }
        if let video = track as? RTCVideoTrack {
            await installRemoteVideo(video, peer: peer)
        }
    }

    func installRemoteVideo(_ track: RTCVideoTrack, peer: Peer) async {
        guard track !== peer.remoteVideoTrack else { return }
        peer.remoteVideoTrack = track
        await registry.setTrack(RTCVideoTrackBox(track), kind: .remote)
        continuation.yield(.remoteVideo(pc: peer.handle, available: true))
    }

    func startCapture(_ peer: Peer) async {
        guard let capturer = peer.capturer, peer.cameraOn else { return }
        let position = cameraState.position
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == position })
            ?? RTCCameraVideoCapturer.captureDevices().first
        else {
            emitError(peer.handle, op: "attachVideoSender", reason: "no camera available", fatal: false)
            return
        }
        guard let format = preferredFormat(for: device) else {
            emitError(peer.handle, op: "attachVideoSender", reason: "camera has no supported format", fatal: false)
            return
        }
        let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        let fps = max(15, min(30, Int(maxFPS.rounded(.down))))
        let handle = peer.handle

        let started: Bool = await withCheckedContinuation { continuation in
            capturer.startCapture(with: device, format: format, fps: fps) { error in
                continuation.resume(returning: error == nil)
            }
        }
        guard peers[handle] === peer else { return }
        if started {
            continuation.yield(.camera(pc: handle, mirrored: WebRTCCameraState.mirrors(device.position)))
            continuation.yield(.localVideo(pc: handle, available: true))
        } else {
            emitError(handle, op: "attachVideoSender", reason: "camera capture failed", fatal: false)
        }
    }

    func stopCapture(_ peer: Peer) async {
        guard let capturer = peer.capturer else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            capturer.stopCapture { continuation.resume() }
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

    func createOffer(_ connection: RTCPeerConnection, constraints: RTCMediaConstraints) async throws -> (type: RTCSdpType, sdp: String) {
        try await withCheckedThrowingContinuation { continuation in
            connection.offer(for: constraints) { description, error in
                if let description {
                    continuation.resume(returning: (description.type, description.sdp))
                } else {
                    continuation.resume(throwing: error ?? WebRTCFailure("WebRTC offer creation failed"))
                }
            }
        }
    }

    func createAnswer(_ connection: RTCPeerConnection, constraints: RTCMediaConstraints) async throws -> (type: RTCSdpType, sdp: String) {
        try await withCheckedThrowingContinuation { continuation in
            connection.answer(for: constraints) { description, error in
                if let description {
                    continuation.resume(returning: (description.type, description.sdp))
                } else {
                    continuation.resume(throwing: error ?? WebRTCFailure("WebRTC answer creation failed"))
                }
            }
        }
    }

    func applyLocalDescription(_ connection: RTCPeerConnection, type: RTCSdpType, sdp: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.setLocalDescription(RTCSessionDescription(type: type, sdp: sdp)) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    func applyRemoteDescription(_ connection: RTCPeerConnection, type: RTCSdpType, sdp: String) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            connection.setRemoteDescription(RTCSessionDescription(type: type, sdp: sdp)) { error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }

    static func direction(_ wire: String) -> RTCRtpTransceiverDirection {
        switch wire {
        case "sendonly": .sendOnly
        case "recvonly": .recvOnly
        case "inactive": .inactive
        default: .sendRecv
        }
    }

    func emitHost(_ pc: String, _ type: String, _ fields: TackyArgs) {
        continuation.yield(.host(pc: pc, type: type, fields: fields))
    }

    func emitError(_ pc: String, op: String, reason: String, fatal: Bool, extra: TackyArgs = [:]) {
        var fields = extra
        fields["op"] = .string(op)
        fields["reason"] = .string(reason)
        fields["fatal"] = .number(fatal ? 1 : 0)
        emitHost(pc, "error", fields)
    }
}

private extension WebRTCWrapper.Peer {
    /// A video transceiver exists, so offers and answers ask for video.
    var wantsVideo: Bool {
        connection.transceivers.contains { $0.mediaType == .video }
    }
}
