import AVFoundation
import CoreVideo
import Foundation
import WebRTC

final actor WebRTCWrapper {
    private weak var service: CallService?
    private lazy var connDelegate: PeerConnectionDelegateProxy = .init(box: self)
    private let factory: RTCPeerConnectionFactory

    private var peerConnection: RTCPeerConnection?
    private var audioTrack: RTCAudioTrack?
    private var videoSource: RTCVideoSource?
    private var capturer: RTCCameraVideoCapturer?

    private var localVideoTrack: RTCVideoTrack?
    private var remoteVideoTrack: RTCVideoTrack?
    private var pendingLocalViews: [ObjectIdentifier: RTCMTLVideoView] = [:]
    private var pendingRemoteViews: [ObjectIdentifier: RTCMTLVideoView] = [:]

    private var defaultConfig: RTCConfiguration {
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        config.continualGatheringPolicy = .gatherContinually
        let stun = RTCIceServer(urlStrings: [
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
        config.iceServers = [stun]
        return config
    }

    init() {
        let encoderFactory = RTCDefaultVideoEncoderFactory()
        let decoderFactory = RTCDefaultVideoDecoderFactory()
        let rtcFactory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
        factory = rtcFactory
    }

    func setService(service: CallService) {
        self.service = service
    }

    func startOutgoing(video: Bool) throws {
        peerConnection = factory.peerConnection(
            with: defaultConfig,
            constraints: RTCMediaConstraints(
                mandatoryConstraints: nil,
                optionalConstraints: nil
            ),
            delegate: connDelegate
        )
        guard let peerConnection else { throw WebRTCAsyncError.connectionCreateError }

        let audioSource = factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let audioTrack = factory.audioTrack(with: audioSource, trackId: "audio0")
        _ = peerConnection.add(audioTrack, streamIds: ["stream0"])
        self.audioTrack = audioTrack

        if video {
            let videoSource = factory.videoSource()
            let localVideoTrack = factory.videoTrack(with: videoSource, trackId: "video0")
            _ = peerConnection.add(localVideoTrack, streamIds: ["stream0"])
            self.videoSource = videoSource
            self.localVideoTrack = localVideoTrack

            let capturer = RTCCameraVideoCapturer(delegate: videoSource)
            self.capturer = capturer

            let preferredPixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange

            if
                let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front),
                let format = RTCCameraVideoCapturer.format(
                    for: device,
                    preferredWidth: 1280,
                    preferredHeight: 720,
                    preferredOutputPixelFormat: preferredPixelFormat
                )
            {
                let fps = RTCCameraVideoCapturer.fps(for: format)
                capturer.startCapture(with: device, format: format, fps: fps) { error in
                    if let error {
                        print("RTCCameraVideoCapturer startCapture error:", error)
                    }
                }
            } else {
                print("RTCCameraVideoCapturer: no suitable camera device/format")
            }

            flushPendingLocalIfNeeded()
        }

        let service = self.service
        Task {
            await service?.webRtcTracksReady(withVideo: video)
        }
    }

    fileprivate func peerConnectionStateChanged(_ rawState: Int) {
        print("WebRTC peer connection state changed", rawState)
    }

    fileprivate func peerConnectionShouldNegotiate() {
        print("WebRTC peer connection should negotiate")
    }

    fileprivate func peerConnectionGeneratedCandidate(_ candidate: IceCandidateDTO) {
        print("WebRTC peer connection should negotiate", candidate)
    }

    func attachRenderer(kind: CallVideoKind, view: RTCMTLVideoView) {
        let key = ObjectIdentifier(view)
        switch kind {
        case .local:
            if let localVideoTrack {
                localVideoTrack.add(view)
            } else {
                pendingLocalViews[key] = view
            }

        case .remote:
            if let remoteVideoTrack {
                remoteVideoTrack.add(view)
            } else {
                pendingRemoteViews[key] = view
            }
        }
    }

    func detachRenderer(kind: CallVideoKind, view: RTCMTLVideoView) {
        let key = ObjectIdentifier(view)
        switch kind {
        case .local:
            pendingLocalViews.removeValue(forKey: key)
            localVideoTrack?.remove(view)

        case .remote:
            pendingRemoteViews.removeValue(forKey: key)
            remoteVideoTrack?.remove(view)
        }
    }

    private func flushPendingLocalIfNeeded() {
        guard let localVideoTrack else { return }
        for view in pendingLocalViews.values {
            localVideoTrack.add(view)
        }
        pendingLocalViews.removeAll()
    }
}

// MARK: - Peer connection delegate
final class PeerConnectionDelegateProxy: NSObject, RTCPeerConnectionDelegate {
    weak var box: WebRTCWrapper?

    init(box: WebRTCWrapper) {
        self.box = box
        super.init()
    }

    func peerConnection(_: RTCPeerConnection, didChange state: RTCIceConnectionState) {
        guard let box else { return }
        let rawValue = state.rawValue
        Task {
            await box.peerConnectionStateChanged(rawValue)
        }
    }

    func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        let dto = IceCandidateDTO.fromRTC(candidate)
        guard let box else { return }
        Task {
            await box.peerConnectionGeneratedCandidate(dto)
        }
    }

    func peerConnection(_: RTCPeerConnection, didAdd stream: RTCMediaStream) {
        print(stream)
        // guard let box else { return }
        // box.handleRemoteMediaStream(stream)
    }

    func peerConnectionShouldNegotiate(_: RTCPeerConnection) {
        guard let box else { return }
        Task {
            await box.peerConnectionShouldNegotiate()
        }
    }

    // Keep empty stubs for the rest (WebRTC requires them).
    func peerConnection(_: RTCPeerConnection, didChange _: RTCSignalingState) {}
    func peerConnection(_: RTCPeerConnection, didRemove _: RTCMediaStream) {}
    func peerConnection(_: RTCPeerConnection, didChange _: RTCIceGatheringState) {}
    func peerConnection(_: RTCPeerConnection, didRemove _: [RTCIceCandidate]) {}
    func peerConnection(_: RTCPeerConnection, didOpen _: RTCDataChannel) {}
}

// @MainActor
// final class WebRTCBox: NSObject {
//     private let core: CallCore
//     private let factory: RTCPeerConnectionFactory
//     private let videoBridge: VideoBridge
//     private var activeCallId: CallID?
//
//     private var localBindings: [CallID: UUID] = [:]
//     private var remoteBindings: [CallID: UUID] = [:]
//
//     private var localVideoTracks: [CallID: RTCVideoTrack] = [:]
//     private var remoteVideoTracks: [CallID: RTCVideoTrack] = [:]
//     private var localAudioTracks: [CallID: RTCAudioTrack] = [:]
//
//     private var capturers: [CallID: RTCCameraVideoCapturer] = [:]
//     private var mediaAttachedCallIds: Set<CallID> = []
//
//     // Later step: keep peerConnection(s) here (busy-only => single field).
//     private var peerConnection: RTCPeerConnection?
//     private var peerConnectionDelegate: PeerConnectionDelegateProxy?
//
//     private var localIceCandidateSink: (@Sendable (CallID, IceCandidateDTO) -> Void)?
//
//     private var remoteSdpAppliedCallIds: Set<CallID> = []
//     private var pendingRemoteIceCandidates: [CallID: [IceCandidateDTO]] = [:]
//
//     private var desiredAudioOutput: AudioOutputDTO?
//     private var routeChangeObserver: NSObjectProtocol?
//
//     init(core: CallCore) {
//         self.core = core
//
//         videoBridge = VideoBridge()
//
//         let encoderFactory = RTCDefaultVideoEncoderFactory()
//         let decoderFactory = RTCDefaultVideoDecoderFactory()
//         let rtcFactory = RTCPeerConnectionFactory(encoderFactory: encoderFactory, decoderFactory: decoderFactory)
//
//         factory = rtcFactory
//     }
//
//     func currentCallId() -> CallID? { activeCallId }
//
//     func register(view: CallVideoView) { videoBridge.register(view: view) }
//     func unregister(viewId: UUID) { videoBridge.unregister(viewId: viewId) }
//
//     func bindLocalPreview(callId: CallID, viewId: ViewID) {
//         localBindings[callId] = viewId
//         attachIfPossibleLocal(callId: callId)
//     }
//
//     func unbindLocalPreview(callId: CallID, viewId: ViewID) {
//         guard localBindings[callId] == viewId else { return }
//         detachLocal(callId: callId, viewId: viewId)
//         localBindings[callId] = nil
//     }
//
//     func bindRemoteVideo(callId: CallID, viewId: ViewID) {
//         remoteBindings[callId] = viewId
//         attachIfPossibleRemote(callId: callId)
//     }
//
//     func unbindRemoteVideo(callId: CallID, viewId: ViewID) {
//         guard remoteBindings[callId] == viewId else { return }
//         detachRemote(callId: callId, viewId: viewId)
//         remoteBindings[callId] = nil
//     }
//
//     func startOutgoing(callId: CallID) async {
//         activeCallId = callId
//         prepareLocalMedia(callId: callId)
//
//         // TODO: inject specific ICE servers later, for now
//         // we use default
//         let servers = defaultStunIceServers()
//         ensurePeerConnection(iceServers: servers)
//
//         //
//         attachLocalTracksIfNeeded(callId: callId)
//     }
//
//     func end(callId: CallID) async {
//         guard activeCallId == callId else { return }
//
//         stopAudioRouteMonitoring()
//         desiredAudioOutput = nil
//
//         await stopCaptureIfNeeded(callId: callId)
//
//         peerConnection?.close()
//         peerConnection = nil
//         peerConnectionDelegate = nil
//
//         cleanupCall(callId: callId)
//         activeCallId = nil
//
//         deactivateAudioIfPossible()
//     }
//
//     func setMuted(callId: CallID, isMuted: Bool) {
//         guard let audioTrack = localAudioTracks[callId] else { return }
//         audioTrack.isEnabled = !isMuted
//     }
//
//     func acceptIncoming(callId _: CallID) async {
//         // TODO: add this
//         // prepareMediaForCall(callId: callId)
//     }
//
//     func ensurePeerConnection(iceServers: [RTCIceServer]) {
//         if peerConnection != nil { return }
//         peerConnection = createPeerConnection(iceServers: iceServers)
//     }
//
//     private func createPeerConnection(iceServers: [RTCIceServer]) -> RTCPeerConnection? {
//         let configuration = RTCConfiguration()
//         configuration.iceServers = iceServers
//         configuration.sdpSemantics = .unifiedPlan
//         configuration.continualGatheringPolicy = .gatherContinually
//
//         // Optional: tighten privacy a bit.
//         // configuration.iceTransportPolicy = .all
//         let constraints = RTCMediaConstraints(
//             mandatoryConstraints: nil,
//             optionalConstraints: [
//                 "DtlsSrtpKeyAgreement": "true"
//             ]
//         )
//
//         let delegate = PeerConnectionDelegateProxy(box: self)
//         peerConnectionDelegate = delegate
//
//         let connection = factory.peerConnection(
//             with: configuration,
//             constraints: constraints,
//             delegate: delegate
//         )
//
//         return connection
//     }
//
//     private func prepareLocalMedia(callId: CallID) {
//         if localVideoTracks[callId] == nil {
//             let videoSource = factory.videoSource()
//             let videoTrack = factory.videoTrack(with: videoSource, trackId: "localVideo")
//             localVideoTracks[callId] = videoTrack
//
//             // Camera is always on.
//             ensureCapturer(callId: callId, videoSource: videoSource)
//             attachIfPossibleLocal(callId: callId)
//         }
//
//         if localAudioTracks[callId] == nil {
//             let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
//             let audioSource = factory.audioSource(with: constraints)
//             let audioTrack = factory.audioTrack(with: audioSource, trackId: "localAudio")
//             localAudioTracks[callId] = audioTrack
//         }
//     }
//
//     private func ensureCapturer(callId: CallID, videoSource: RTCVideoSource) {
//         if capturers[callId] != nil { return }
//
//         let capturer = RTCCameraVideoCapturer(delegate: videoSource)
//         capturers[callId] = capturer
//
//         // Later step: choose device/format/fps and start capture.
//         // startCapture(device:format:fps:) requires concrete device/format selection.
//     }
//
//     private func attachLocalTracksIfNeeded(callId: UUID) {
//         guard mediaAttachedCallIds.contains(callId) == false else { return }
//         guard let connection = peerConnection else { return }
//
//         // Unified Plan: use transceivers.
//         let initParams = RTCRtpTransceiverInit()
//         initParams.direction = .sendRecv
//         initParams.streamIds = ["stream"]
//
//         if let audioTrack = localAudioTracks[callId] {
//             _ = connection.addTransceiver(with: audioTrack, init: initParams)
//         }
//
//         if let videoTrack = localVideoTracks[callId] {
//             _ = connection.addTransceiver(with: videoTrack, init: initParams)
//         }
//
//         mediaAttachedCallIds.insert(callId)
//     }
//
//     private func attachIfPossibleLocal(callId: CallID) {
//         guard let viewId = localBindings[callId] else { return }
//         guard let track = localVideoTracks[callId] else { return }
//         videoBridge.attach(track: track, to: viewId)
//     }
//
//     private func attachIfPossibleRemote(callId: CallID) {
//         guard let viewId = remoteBindings[callId] else { return }
//         guard let track = remoteVideoTracks[callId] else { return }
//         videoBridge.attach(track: track, to: viewId)
//     }
//
//     private func detachLocal(callId: CallID, viewId: UUID) {
//         guard let track = localVideoTracks[callId] else { return }
//         videoBridge.detach(track: track, from: viewId)
//     }
//
//     private func detachRemote(callId: CallID, viewId: UUID) {
//         guard let track = remoteVideoTracks[callId] else { return }
//         videoBridge.detach(track: track, from: viewId)
//     }
//
//     private func cleanupCall(callId: CallID) {
//         if let viewId = localBindings[callId], let track = localVideoTracks[callId] {
//             videoBridge.detach(track: track, from: viewId)
//         }
//
//         if let viewId = remoteBindings[callId], let track = remoteVideoTracks[callId] {
//             videoBridge.detach(track: track, from: viewId)
//         }
//
//         localBindings[callId] = nil
//         remoteBindings[callId] = nil
//
//         localVideoTracks[callId] = nil
//         remoteVideoTracks[callId] = nil
//         localAudioTracks[callId] = nil
//
//         capturers[callId] = nil
//         peerConnection = nil
//         mediaAttachedCallIds.remove(callId)
//         remoteSdpAppliedCallIds.remove(callId)
//         pendingRemoteIceCandidates[callId] = nil
//     }
//
//     private func stopCaptureIfNeeded(callId: UUID) async {
//         guard let capturer = capturers[callId] else { return }
//
//         await withCheckedContinuation { continuation in
//             capturer.stopCapture {
//                 Task { @MainActor in
//                     continuation.resume()
//                 }
//             }
//         }
//
//         capturers[callId] = nil
//     }
//
//     private func onIceConnected(callId: CallID) {
//         Task {
//             await core.notifyIceConnected(callId: callId)
//         }
//     }
//
//     private func makeOfferConstraints() -> RTCMediaConstraints {
//         // Unified Plan usually doesn't need OfferToReceive*, but it's fine to set.
//         RTCMediaConstraints(
//             mandatoryConstraints: [
//                 "OfferToReceiveAudio": "true",
//                 "OfferToReceiveVideo": "true"
//             ],
//             optionalConstraints: nil
//         )
//     }
//
//     private func createOfferSdp(connection: RTCPeerConnection, constraints: RTCMediaConstraints) async -> String? {
//         await withCheckedContinuation { continuation in
//             connection.offer(for: constraints) { sdp, _ in
//                 let sdpString = sdp?.sdp
//
//                 // Ensure we resume on MainActor (callback queue is not guaranteed).
//                 Task { @MainActor in
//                     continuation.resume(returning: sdpString)
//                 }
//             }
//         }
//     }
//
//     private func setLocalDescription(connection: RTCPeerConnection, sdp: RTCSessionDescription) async -> Bool {
//         await withCheckedContinuation { continuation in
//             connection.setLocalDescription(sdp) { error in
//                 continuation.resume(returning: error == nil)
//             }
//         }
//     }
//
//     private func makeAnswerConstraints() -> RTCMediaConstraints {
//         RTCMediaConstraints(
//             mandatoryConstraints: nil,
//             optionalConstraints: nil
//         )
//     }
//
//     private func createAnswerSdp(connection: RTCPeerConnection, constraints: RTCMediaConstraints) async -> String? {
//         await withCheckedContinuation { continuation in
//             connection.answer(for: constraints) { sdp, _ in
//                 let sdpString = sdp?.sdp
//
//                 Task { @MainActor in
//                     continuation.resume(returning: sdpString)
//                 }
//             }
//         }
//     }
//
//     private func setRemoteDescription(connection: RTCPeerConnection, sdp: RTCSessionDescription) async -> Bool {
//         await withCheckedContinuation { continuation in
//             connection.setRemoteDescription(sdp) { error in
//                 Task { @MainActor in
//                     continuation.resume(returning: error == nil)
//                 }
//             }
//         }
//     }
//
//     private func addIceCandidate(connection: RTCPeerConnection, candidate: RTCIceCandidate) async -> Bool {
//         await withCheckedContinuation { continuation in
//             connection.add(candidate) { error in
//                 Task { @MainActor in
//                     continuation.resume(returning: error == nil)
//                 }
//             }
//         }
//     }
//
//     private func markRemoteSdpAppliedAndFlush(callId: CallID) async {
//         remoteSdpAppliedCallIds.insert(callId)
//
//         Task {
//             await core.notifyRemoteSdpApplied(callId: callId)
//         }
//
//         guard let buffered = pendingRemoteIceCandidates[callId], buffered.isEmpty == false else { return }
//         pendingRemoteIceCandidates[callId] = []
//
//         guard let connection = peerConnection else { return }
//
//         for dto in buffered {
//             let rtcCandidate = RTCIceCandidate(
//                 sdp: dto.sdp,
//                 sdpMLineIndex: dto.sdpMLineIndex,
//                 sdpMid: dto.sdpMid
//             )
//
//             _ = await addIceCandidate(connection: connection, candidate: rtcCandidate)
//         }
//     }
//
//     func handleIceConnectionStateChanged(_ newState: RTCIceConnectionState) {
//         guard let callId = activeCallId else { return }
//
//         let mapped: TransportStateDTO
//
//         switch newState {
//         case .new, .checking:
//             mapped = .checking
//
//         case .connected, .completed:
//             mapped = .connected
//
//         case .disconnected:
//             mapped = .disconnected
//
//         case .failed:
//             mapped = .failed
//
//         case .closed:
//             mapped = .closed
//
//         default:
//             mapped = .failed
//         }
//
//         Task {
//             await core.notifyTransportState(callId: callId, state: mapped)
//         }
//     }
//
//     func handleLocalIceCandidate(_ candidate: RTCIceCandidate) {
//         let dto = IceCandidateDTO(
//             sdp: candidate.sdp,
//             sdpMid: candidate.sdpMid,
//             sdpMLineIndex: candidate.sdpMLineIndex
//         )
//
//         guard let activeCallId else {
//             fatalError("something wrong here!")
//         }
//
//         localIceCandidateSink?(activeCallId, dto)
//     }
//
//     func handleRemoteMediaStream(_ stream: RTCMediaStream) {
//         guard let callId = activeCallId else { return }
//
//         if let remoteVideo = stream.videoTracks.first {
//             remoteVideoTracks[callId] = remoteVideo
//             attachIfPossibleRemote(callId: callId)
//         }
//     }
//
//     func didActivateCallKitAudioSession(_ audioSession: AVAudioSession) {
//         startAudioRouteMonitoring()
//
//         // WebRTC recommends using RTCAudioSession wrapper.
//         RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
//             let rtcSession = RTCAudioSession.sharedInstance()
//             rtcSession.lockForConfiguration()
//             defer { rtcSession.unlockForConfiguration() }
//
//             do {
//                 // Apply WebRTC preset config (Snikket-style).
//                 try rtcSession.setConfiguration(RTCAudioSessionConfiguration.webRTC())
//
//                 // CallKit already activated AVAudioSession; still safe to ensure active.
//                 try audioSession.setActive(true)
//             } catch {
//                 // Intentionally ignore; CallKit may already own activation.
//             }
//         }
//     }
//
//     func didDeactivateCallKitAudioSession(_ audioSession: AVAudioSession) {
//         stopAudioRouteMonitoring()
//
//         RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
//             let rtcSession = RTCAudioSession.sharedInstance()
//             rtcSession.lockForConfiguration()
//             defer { rtcSession.unlockForConfiguration() }
//
//             do {
//                 try audioSession.setActive(false, options: .notifyOthersOnDeactivation)
//             } catch {
//                 // ignore
//             }
//         }
//     }
//
//     func deactivateAudioIfPossible() {
//         RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
//             do {
//                 try AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
//             } catch {
//                 // ignore
//             }
//         }
//     }
//
//     @MainActor
//     func availableAudioOutputs() -> [AudioOutputDTO] {
//         let route = AVAudioSession.sharedInstance().currentRoute
//         let hasBluetooth = route.outputs.contains { output in
//             switch output.portType {
//             case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE:
//                 return true
//
//             default:
//                 return false
//             }
//         }
//
//         if hasBluetooth {
//             return [.receiver, .speaker, .bluetooth]
//         } else {
//             return [.receiver, .speaker]
//         }
//     }
//
//     @MainActor
//     func setAudioOutput(_ output: AudioOutputDTO) {
//         desiredAudioOutput = output
//
//         if output == .bluetooth, isBluetoothAvailableNow() == false {
//             // Keep user's intent, but apply receiver for now.
//             applyAudioOutput(.receiver)
//             return
//         }
//
//         applyAudioOutput(output)
//     }
//
//     @MainActor
//     func startAudioRouteMonitoring() {
//         guard routeChangeObserver == nil else { return }
//
//         routeChangeObserver = NotificationCenter.default.addObserver(
//             forName: AVAudioSession.routeChangeNotification,
//             object: AVAudioSession.sharedInstance(),
//             queue: nil
//         ) { [weak self] _ in
//             Task { @MainActor in
//                 self?.handleAudioRouteChange()
//             }
//         }
//     }
//
//     @MainActor
//     func stopAudioRouteMonitoring() {
//         if let observer = routeChangeObserver {
//             NotificationCenter.default.removeObserver(observer)
//         }
//         routeChangeObserver = nil
//     }
//
//     @MainActor
//     private func handleAudioRouteChange() {
//         guard let desired = desiredAudioOutput else { return }
//
//         if desired == .bluetooth, isBluetoothAvailableNow() == false {
//             // Still no bluetooth; keep receiver.
//             applyAudioOutput(.receiver)
//             return
//         }
//
//         applyAudioOutput(desired)
//     }
//
//     private func applyAudioOutput(_ output: AudioOutputDTO) {
//         RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
//             let audioSession = AVAudioSession.sharedInstance()
//             let rtcSession = RTCAudioSession.sharedInstance()
//
//             rtcSession.lockForConfiguration()
//             defer { rtcSession.unlockForConfiguration() }
//
//             do {
//                 switch output {
//                 case .receiver:
//                     try audioSession.overrideOutputAudioPort(.none)
//                     try audioSession.setCategory(.playAndRecord, options: [
//                         .allowBluetoothHFP,
//                         .allowBluetoothA2DP
//                     ])
//                     try audioSession.setMode(.voiceChat)
//
//                 case .speaker:
//                     try audioSession.setCategory(.playAndRecord, options: [
//                         .defaultToSpeaker,
//                         .allowBluetoothHFP,
//                         .allowBluetoothA2DP
//                     ])
//                     try audioSession.overrideOutputAudioPort(.speaker)
//                     try audioSession.setMode(.voiceChat)
//
//                 case .bluetooth:
//                     try audioSession.overrideOutputAudioPort(.none)
//                     try audioSession.setCategory(.playAndRecord, options: [
//                         .allowBluetoothHFP,
//                         .allowBluetoothA2DP
//                     ])
//                     try audioSession.setMode(.voiceChat)
//                 }
//             } catch {
//                 // ignore
//             }
//         }
//     }
//
//     private func isBluetoothAvailableNow() -> Bool {
//         AVAudioSession.sharedInstance().currentRoute.outputs.contains { output in
//             switch output.portType {
//             case .bluetoothHFP, .bluetoothA2DP, .bluetoothLE:
//                 return true
//
//             default:
//                 return false
//             }
//         }
//     }
// }
//
// // MARK: - SDP/ICE
// extension WebRTCBox {
//     func createLocalOffer(callId: CallID) async -> LocalSdp? {
//         guard activeCallId == callId else { return nil }
//         guard let connection = peerConnection else { return nil }
//
//         let constraints = makeOfferConstraints()
//
//         guard let sdpString = await createOfferSdp(connection: connection, constraints: constraints) else {
//             return nil
//         }
//
//         let offer = RTCSessionDescription(type: .offer, sdp: sdpString)
//
//         let ok = await setLocalDescription(connection: connection, sdp: offer)
//         guard ok else { return nil }
//
//         return LocalSdp(kind: .offer, sdp: sdpString)
//     }
//
//     func applyRemoteAnswer(callId: UUID, remoteAnswerSdp: String) async -> Bool {
//         guard activeCallId == callId else { return false }
//         guard let connection = peerConnection else { return false }
//
//         let remoteAnswer = RTCSessionDescription(type: .answer, sdp: remoteAnswerSdp)
//         let ok = await setRemoteDescription(connection: connection, sdp: remoteAnswer)
//         guard ok else { return false }
//
//         await markRemoteSdpAppliedAndFlush(callId: callId)
//         return true
//     }
//
//     func applyRemoteOfferAndCreateAnswer(callId: CallID, remoteOfferSdp: String) async -> LocalSdp? {
//         guard activeCallId == callId else { return nil }
//         guard let connection = peerConnection else { return nil }
//
//         let remoteOffer = RTCSessionDescription(type: .offer, sdp: remoteOfferSdp)
//
//         let remoteOk = await setRemoteDescription(connection: connection, sdp: remoteOffer)
//         guard remoteOk else { return nil }
//         await markRemoteSdpAppliedAndFlush(callId: callId)
//
//         let constraints = makeAnswerConstraints()
//
//         guard let answerSdpString = await createAnswerSdp(connection: connection, constraints: constraints) else {
//             return nil
//         }
//
//         let localAnswer = RTCSessionDescription(type: .answer, sdp: answerSdpString)
//
//         let localOk = await setLocalDescription(connection: connection, sdp: localAnswer)
//         guard localOk else { return nil }
//
//         return LocalSdp(kind: .answer, sdp: answerSdpString)
//     }
//
//     func applyRemoteIceCandidate(callId: CallID, candidate: IceCandidateDTO) async -> Bool {
//         guard activeCallId == callId else { return false }
//
//         if remoteSdpAppliedCallIds.contains(callId) == false {
//             pendingRemoteIceCandidates[callId, default: []].append(candidate)
//             return true
//         }
//
//         guard let connection = peerConnection else { return false }
//
//         let rtcCandidate = RTCIceCandidate(
//             sdp: candidate.sdp,
//             sdpMLineIndex: candidate.sdpMLineIndex,
//             sdpMid: candidate.sdpMid
//         )
//
//         return await addIceCandidate(connection: connection, candidate: rtcCandidate)
//     }
//
//     func setLocalIceCandidateSink(_ sink: (@Sendable (CallID, IceCandidateDTO) -> Void)?) {
//         localIceCandidateSink = sink
//     }
// }
