// import AVFoundation
// import CallKit
// import Foundation
// import PushKit
// @preconcurrency import WebRTC
//
// enum WebRTCSignalEvent: Sendable {
//     case localSdp(uuid: UUID, type: String, sdp: String)
//     case localIce(uuid: UUID, sdpMid: String, mLine: Int32, candidate: String)
//     case iceState(uuid: UUID, state: String)
//     case connectionState(uuid: UUID, state: String)
// }
//
// protocol WebRTCEngine: Sendable {
//     var events: AsyncStream<WebRTCSignalEvent> { get }
//
//     func start(uuid: UUID, hasVideo: Bool, iceServers: [RTCIceServer]) throws
//     func stop(uuid: UUID)
//
//     func makeOffer(uuid: UUID)
//     func makeAnswer(uuid: UUID)
//
//     func setRemoteSdp(uuid: UUID, type: String, sdp: String)
//     func addRemoteIce(uuid: UUID, sdpMid: String, mLine: Int32, candidate: String)
//
//     func callKitDidActivateAudio(_ session: AVAudioSession)
//     func callKitDidDeactivateAudio(_ session: AVAudioSession)
//
//     func setMuted(_ muted: Bool)
//     func setSpeaker(_ speaker: Bool)
//
//     func startCaptureLocalVideo()
//     func stopCaptureLocalVideo()
//
//     func renderLocalVideo(to renderer: RTCVideoRenderer)
//     func renderRemoteVideo(to renderer: RTCVideoRenderer)
// }
//
// final class WebRTCEngineImpl: NSObject, WebRTCEngine {
//     var events: AsyncStream<WebRTCSignalEvent> { eventStream }
//     private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: WebRTCSignalEvent.self, bufferingPolicy: .unbounded)
//
//     private static let factory: RTCPeerConnectionFactory = {
//         RTCInitializeSSL()
//         return RTCPeerConnectionFactory()
//     }()
//
//     private var callUuid: UUID?
//
//     private var peerConnection: RTCPeerConnection?
//     private var audioTrack: RTCAudioTrack?
//     private var videoTrack: RTCVideoTrack?
//     private var videoSender: RTCRtpSender?
//     private var localVideoSource: RTCVideoSource?
//     private var videoCapturer: RTCCameraVideoCapturer?
//
//     // MARK: - Monal-style barriers
//
//     /// ICE candidates must not be applied before remote SDP is set.
//     /// We buffer and flush immediately after `setRemoteDescription` succeeds.
//     private var remoteSdpSet: Bool = false
//     private var pendingRemoteIce: [RTCIceCandidate] = []
//
//     // MARK: - Audio (CallKit barrier)
//
//     private var activeAudioSession: AVAudioSession?
//     private var speakerEnabled: Bool = false
//
//     // MARK: - Video renderers
//
//     private weak var localRenderer: RTCVideoRenderer?
//     private weak var remoteRenderer: RTCVideoRenderer?
//
//     func start(uuid: UUID, hasVideo: Bool, iceServers: [RTCIceServer]) throws {
//         stop(uuid: uuid)
//
//         callUuid = uuid
//         remoteSdpSet = false
//         pendingRemoteIce.removeAll()
//
//         // We do *manual audio* because CallKit owns AVAudioSession lifecycle.
//         // WebRTC audio must be enabled only after `provider(_:didActivate:)`.
//         configureWebRTCAudioForCallKit()
//
//         let configuration = RTCConfiguration()
//         configuration.iceServers = iceServers
//         configuration.sdpSemantics = .unifiedPlan
//         configuration.continualGatheringPolicy = .gatherContinually
//
//         let constraints = RTCMediaConstraints(
//             mandatoryConstraints: nil,
//             optionalConstraints: ["DtlsSrtpKeyAgreement": "true"]
//         )
//
//         let connection = WebRTCEngineImpl.factory.peerConnection(
//             with: configuration,
//             constraints: constraints,
//             delegate: self
//         )
//         peerConnection = connection
//
//         // Audio track
//         let audioSource = WebRTCEngineImpl.factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
//         let audioTrack = WebRTCEngineImpl.factory.audioTrack(with: audioSource, trackId: "audio0")
//         self.audioTrack = audioTrack
//         connection?.add(audioTrack, streamIds: ["stream0"])
//
//         if hasVideo {
//             // Create video track but start capture lazily.
//             let videoSource = WebRTCEngineImpl.factory.videoSource()
//             localVideoSource = videoSource
//             let videoTrack = WebRTCEngineImpl.factory.videoTrack(with: videoSource, trackId: "video0")
//             self.videoTrack = videoTrack
//
//             let sender = connection?.add(videoTrack, streamIds: ["stream0"])
//             videoSender = sender
//
//             // Attach local renderer if already set.
//             if let localRenderer {
//                 videoTrack.add(localRenderer)
//             }
//         }
//     }
//
//     func stop(uuid: UUID) {
//         guard callUuid == nil || callUuid == uuid else { return }
//
//         stopCaptureLocalVideo()
//
//         if let localRenderer, let videoTrack {
//             videoTrack.remove(localRenderer)
//         }
//
//         peerConnection?.close()
//         peerConnection = nil
//
//         audioTrack = nil
//         videoTrack = nil
//         videoSender = nil
//         localVideoSource = nil
//
//         callUuid = nil
//         remoteSdpSet = false
//         pendingRemoteIce.removeAll()
//
//         activeAudioSession = nil
//     }
//
//     // MARK: - Negotiation
//
//     func makeOffer(uuid: UUID) {
//         guard callUuid == uuid else { return }
//         guard let peerConnection else { return }
//
//         let constraints = RTCMediaConstraints(
//             mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"],
//             optionalConstraints: nil
//         )
//
//         peerConnection.offer(for: constraints) { [weak self] sdp, error in
//             guard let self else { return }
//             if let error {
//                 eventContinuation.yield(.connectionState(uuid: uuid, state: "offer:error:\(error.localizedDescription)"))
//                 return
//             }
//             guard let sdp else { return }
//
//             peerConnection.setLocalDescription(sdp) { setError in
//                 if let setError {
//                     self.eventContinuation.yield(.connectionState(uuid: uuid, state: "setLocalOffer:error:\(setError.localizedDescription)"))
//                     return
//                 }
//                 self.eventContinuation.yield(.localSdp(uuid: uuid, type: "offer", sdp: sdp.sdp))
//             }
//         }
//     }
//
//     func makeAnswer(uuid: UUID) {
//         guard callUuid == uuid else { return }
//         guard let peerConnection else { return }
//
//         let constraints = RTCMediaConstraints(
//             mandatoryConstraints: ["OfferToReceiveAudio": "true", "OfferToReceiveVideo": "true"],
//             optionalConstraints: nil
//         )
//
//         peerConnection.answer(for: constraints) { [weak self] sdp, error in
//             guard let self else { return }
//             if let error {
//                 self.eventContinuation.yield(.connectionState(uuid: uuid, state: "answer:error:\(error.localizedDescription)"))
//                 return
//             }
//             guard let sdp else { return }
//
//             peerConnection.setLocalDescription(sdp) { setError in
//                 if let setError {
//                     self.eventContinuation.yield(.connectionState(uuid: uuid, state: "setLocalAnswer:error:\(setError.localizedDescription)"))
//                     return
//                 }
//                 self.eventContinuation.yield(.localSdp(uuid: uuid, type: "answer", sdp: sdp.sdp))
//             }
//         }
//     }
//
//     // MARK: - Remote SDP / ICE (Monal ordering)
//
//     func setRemoteSdp(uuid: UUID, type: String, sdp: String) {
//         guard callUuid == uuid else { return }
//         guard let peerConnection else { return }
//
//         let description = RTCSessionDescription(type: sdpTypeFromString(type), sdp: sdp)
//
//         peerConnection.setRemoteDescription(description) { [weak self] error in
//             guard let self else { return }
//             if let error {
//                 self.eventContinuation.yield(.connectionState(uuid: uuid, state: "setRemote:error:\(error.localizedDescription)"))
//                 return
//             }
//
//             // Barrier opens here.
//             self.remoteSdpSet = true
//
//             // Flush queued ICE candidates (Monal behavior).
//             let queued = self.pendingRemoteIce
//             self.pendingRemoteIce.removeAll()
//             for candidate in queued {
//                 peerConnection.add(candidate) { _ in }
//             }
//         }
//     }
//
//     func addRemoteIce(uuid: UUID, sdpMid: String, mLine: Int32, candidate: String) {
//         guard callUuid == uuid else { return }
//         guard let peerConnection else { return }
//
//         let ice = RTCIceCandidate(sdp: candidate, sdpMLineIndex: mLine, sdpMid: sdpMid)
//
//         if remoteSdpSet {
//             peerConnection.add(ice) { _ in }
//         } else {
//             // Do NOT call addIceCandidate before remote SDP — buffer.
//             pendingRemoteIce.append(ice)
//         }
//     }
//
//     // MARK: - CallKit audio barrier
//
//     func callKitDidActivateAudio(_ session: AVAudioSession) {
//         activeAudioSession = session
//
//         // Official WebRTC iOS integration point:
//         // RTCAudioSession must be told when CallKit activates AVAudioSession.
//         // Otherwise audio can be silent or misrouted.
//         RTCAudioSession.sharedInstance().audioSessionDidActivate(session)
//         setWebRTCAudioEnabled(true)
//
//         applySpeakerRoute()
//     }
//
//     func callKitDidDeactivateAudio(_ session: AVAudioSession) {
//         RTCAudioSession.sharedInstance().audioSessionDidDeactivate(session)
//         setWebRTCAudioEnabled(false)
//         activeAudioSession = nil
//     }
//
//     // MARK: - UI toggles
//
//     func setMuted(_ muted: Bool) {
//         audioTrack?.isEnabled = !muted
//     }
//
//     func setSpeaker(_ speaker: Bool) {
//         speakerEnabled = speaker
//         applySpeakerRoute()
//     }
//
//     // MARK: - Video capture / render
//
//     func startCaptureLocalVideo() {
//         guard videoCapturer == nil else { return }
//         guard let localVideoSource else { return }
//
//         let capturer = RTCCameraVideoCapturer(delegate: localVideoSource)
//         videoCapturer = capturer
//
//         guard
//             let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == .front })
//             ?? RTCCameraVideoCapturer.captureDevices().first else { return }
//
//         let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
//         guard let format = formats.last else { return }
//
//         let fpsRanges = format.videoSupportedFrameRateRanges
//         let fps = Int(min(30, fpsRanges.map(\.maxFrameRate).max() ?? 30))
//
//         capturer.startCapture(with: device, format: format, fps: fps)
//     }
//
//     func stopCaptureLocalVideo() {
//         guard let capturer = videoCapturer else { return }
//         capturer.stopCapture()
//         videoCapturer = nil
//     }
//
//     func renderLocalVideo(to renderer: RTCVideoRenderer) {
//         if let localRenderer, localRenderer !== renderer {
//             videoTrack?.remove(localRenderer)
//         }
//         localRenderer = renderer
//         videoTrack?.add(renderer)
//     }
//
//     func renderRemoteVideo(to renderer: RTCVideoRenderer) {
//         remoteRenderer = renderer
//         // Remote track is attached via delegate when receiver track arrives.
//     }
//
//     // MARK: - Helpers
//
//     private func configureWebRTCAudioForCallKit() {
//         let rtcSession = RTCAudioSession.sharedInstance()
//         rtcSession.useManualAudio = true
//         setWebRTCAudioEnabled(false)
//     }
//
//     private func setWebRTCAudioEnabled(_ enabled: Bool) {
//         RTCAudioSession.sharedInstance().isAudioEnabled = enabled
//     }
//
//     private func applySpeakerRoute() {
//         guard let session = activeAudioSession else { return }
//         do {
//             if speakerEnabled {
//                 try session.overrideOutputAudioPort(.speaker)
//             } else {
//                 try session.overrideOutputAudioPort(.none)
//             }
//         } catch {
//             let uuid = callUuid ?? UUID()
//             eventContinuation.yield(.connectionState(uuid: uuid, state: "audioRoute:error:\(error.localizedDescription)"))
//         }
//     }
//
//     private func sdpTypeFromString(_ value: String) -> RTCSdpType {
//         switch value.lowercased() {
//         case "offer":
//             return .offer
//
//         case "answer":
//             return .answer
//
//         default:
//             return .offer
//         }
//     }
// }
//
// extension WebRTCEngineImpl: RTCPeerConnectionDelegate {
//     func peerConnection(_: RTCPeerConnection, didChange _: RTCIceGatheringState) {}
//
//     func peerConnection(_: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
//         guard let callUuid else { return }
//         eventContinuation.yield(.localIce(uuid: callUuid, sdpMid: candidate.sdpMid ?? "0", mLine: candidate.sdpMLineIndex, candidate: candidate.sdp))
//     }
//
//     func peerConnection(_: RTCPeerConnection, didChange stateChanged: RTCIceConnectionState) {
//         guard let callUuid else { return }
//         eventContinuation.yield(.iceState(uuid: callUuid, state: "\(stateChanged.rawValue)"))
//     }
//
//     func peerConnection(_: RTCPeerConnection, didChange stateChanged: RTCPeerConnectionState) {
//         guard let callUuid else { return }
//         eventContinuation.yield(.connectionState(uuid: callUuid, state: "\(stateChanged.rawValue)"))
//     }
//
//     func peerConnection(_: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams _: [RTCMediaStream]) {
//         // Attach remote video track if we have renderer.
//         guard let renderer = remoteRenderer else { return }
//         if let track = rtpReceiver.track as? RTCVideoTrack {
//             track.add(renderer)
//         }
//     }
//
//     func peerConnectionShouldNegotiate(_: RTCPeerConnection) {}
//     func peerConnection(_: RTCPeerConnection, didRemove _: [RTCIceCandidate]) {}
//     func peerConnection(_: RTCPeerConnection, didOpen _: RTCDataChannel) {}
//     func peerConnection(_: RTCPeerConnection, didChange _: RTCSignalingState) {}
//     func peerConnection(_: RTCPeerConnection, didAdd _: RTCMediaStream) {}
//     func peerConnection(_: RTCPeerConnection, didRemove _: RTCMediaStream) {}
//     func peerConnection(_: RTCPeerConnection, didStartReceivingOn _: RTCRtpTransceiver) {}
// }
//
// // ===========================================================================
// enum CallSystemEvent: Sendable {
//     case incomingPush(payload: String)
//     case callKitAnswer(uuid: UUID)
//     case callKitEnd(uuid: UUID)
//     case callKitAudioActivated(session: AVAudioSession)
//     case callKitAudioDeactivated(session: AVAudioSession)
//     case callKitReset
// }
//
// // MARK: - Bridge Protocol
//
// protocol CallSystemBridge: AnyObject {
//     var events: AsyncStream<CallSystemEvent> { get }
//
//     func configureVoipPush()
//     func reportIncoming(uuid: UUID, handle: String, hasVideo: Bool, displayName: String?)
//     func startOutgoing(uuid: UUID, handle: String, hasVideo: Bool)
//     func endCall(uuid: UUID)
// }
//
// /// CallKit + PushKit bridge.
// ///
// /// Design goals (Monal-like):
// /// 1) Only one active call at a time.
// /// 2) CallKit owns AVAudioSession lifecycle.
// ///    We forward didActivate/didDeactivate as events with the active UUID.
// /// 3) Signaling is NOT here. This class is pure "system glue".
// final class CallSystemBridgeImpl: NSObject, CallSystemBridge {
//     var events: AsyncStream<CallSystemEvent> { eventStream }
//     private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: CallSystemEvent.self, bufferingPolicy: .unbounded)
//
//     private let provider: CXProvider
//     private let controller: CXCallController
//     private var pushRegistry: PKPushRegistry?
//
//     /// CallKit does not provide UUID in didActivate/didDeactivate,
//     /// so for "single active call" we bind audio callbacks to this UUID.
//     private var activeUuid: UUID?
//
//     override init() {
//         let configuration = CXProviderConfiguration()
//         configuration.supportsVideo = true
//         configuration.maximumCallsPerCallGroup = 1
//         configuration.maximumCallGroups = 1
//         configuration.supportedHandleTypes = [.generic]
//         configuration.includesCallsInRecents = false
//
//         provider = CXProvider(configuration: configuration)
//         controller = CXCallController()
//
//         super.init()
//
//         provider.setDelegate(self, queue: nil)
//     }
//
//     // MARK: - PushKit
//
//     func configureVoipPush() {
//         let registry = PKPushRegistry(queue: .main)
//         registry.delegate = self
//         registry.desiredPushTypes = [.voIP]
//         pushRegistry = registry
//     }
//
//     // MARK: - CallKit API
//
//     func reportIncoming(uuid: UUID, handle: String, hasVideo: Bool, displayName: String?) {
//         // IMPORTANT:
//         // iOS expects you to report an incoming call quickly after VoIP push.
//         // Otherwise the system may penalize your app.
//         activeUuid = uuid
//
//         let update = CXCallUpdate()
//         update.hasVideo = hasVideo
//         update.remoteHandle = CXHandle(type: .generic, value: handle)
//         update.localizedCallerName = displayName
//
//         provider.reportNewIncomingCall(with: uuid, update: update) { [weak self] error in
//             if let error {
//                 print("reportNewIncomingCall failed: \(error.localizedDescription)")
//                 self?.activeUuid = nil
//             }
//         }
//     }
//
//     func startOutgoing(uuid: UUID, handle: String, hasVideo: Bool) {
//         activeUuid = uuid
//
//         let callHandle = CXHandle(type: .generic, value: handle)
//         let startAction = CXStartCallAction(call: uuid, handle: callHandle)
//         startAction.isVideo = hasVideo
//
//         let transaction = CXTransaction(action: startAction)
//
//         controller.request(transaction) { error in
//             if let error {
//                 print("CXStartCallAction failed: \(error.localizedDescription)")
//             }
//         }
//
//         // Optional but nice:
//         // Tell CallKit about call update early (name/video flag).
//         let update = CXCallUpdate()
//         update.hasVideo = hasVideo
//         update.remoteHandle = callHandle
//         provider.reportCall(with: uuid, updated: update)
//     }
//
//     func endCall(uuid: UUID) {
//         let endAction = CXEndCallAction(call: uuid)
//         let transaction = CXTransaction(action: endAction)
//
//         controller.request(transaction) { error in
//             if let error {
//                 print("CXEndCallAction failed: \(error.localizedDescription)")
//             }
//         }
//     }
// }
//
// // MARK: - CXProviderDelegate
//
// extension CallSystemBridgeImpl: CXProviderDelegate {
//     func providerDidReset(_: CXProvider) {
//         // CallKit reset means system invalidated call state.
//         // You must stop audio/engine and return to idle.
//         activeUuid = nil
//         eventContinuation.yield(.callKitReset)
//     }
//
//     func provider(_: CXProvider, perform action: CXAnswerCallAction) {
//         activeUuid = action.callUUID
//         eventContinuation.yield(.callKitAnswer(uuid: action.callUUID))
//         action.fulfill()
//     }
//
//     func provider(_: CXProvider, perform action: CXEndCallAction) {
//         eventContinuation.yield(.callKitEnd(uuid: action.callUUID))
//         if activeUuid == action.callUUID {
//             activeUuid = nil
//         }
//         action.fulfill()
//     }
//
//     func provider(_: CXProvider, didActivate audioSession: AVAudioSession) {
//         // CRITICAL BARRIER:
//         // CallKit owns AVAudioSession lifecycle.
//         // WebRTC audio must be enabled *after* this callback.
//         eventContinuation.yield(.callKitAudioActivated(session: audioSession))
//     }
//
//     func provider(_: CXProvider, didDeactivate audioSession: AVAudioSession) {
//         eventContinuation.yield(.callKitAudioDeactivated(session: audioSession))
//     }
// }
//
// // MARK: - PKPushRegistryDelegate
//
// extension CallSystemBridgeImpl: PKPushRegistryDelegate {
//     func pushRegistry(_: PKPushRegistry, didUpdate _: PKPushCredentials, for _: PKPushType) {
//         // You forward token to your server here (outside of this bridge, ideally).
//         // No event needed unless your TCA wants it.
//     }
//
//     func pushRegistry(_: PKPushRegistry, didInvalidatePushTokenFor _: PKPushType) {
//         // Token invalidated: tell server to stop sending pushes.
//     }
//
//     func pushRegistry(
//         _: PKPushRegistry,
//         didReceiveIncomingPushWith _: PKPushPayload,
//         for _: PKPushType,
//         completion: @escaping () -> Void
//     ) {
//         // IMPORTANT:
//         // You should call completion quickly.
//         // Heavy work should be done after you report incoming call or dispatch to TCA.
//         // TODO: FIX PUSHES HERE!
//         // emit(.incomingPush(payload: payload.dictionaryPayload))
//         completion()
//     }
// }
//
// // ==========================================================================
// actor CallCoordinator {
//     // MARK: - Public API to TCA
//
//     enum Event: Sendable {
//         // System level
//         case incomingPush(payload: String)
//
//         // User/system actions
//         case answered(uuid: UUID)
//         case ended(uuid: UUID)
//
//         // Timers
//         case timeoutDiscovering(uuid: UUID)
//         case timeoutRinging(uuid: UUID)
//         case timeoutConnecting(uuid: UUID)
//
//         // WebRTC -> signaling
//         case webrtc(WebRTCSignalEvent)
//     }
//
//     struct StartOutgoing: Sendable {
//         let uuid: UUID
//         let handle: String
//         let hasVideo: Bool
//     }
//
//     struct ReportIncoming: Sendable {
//         let uuid: UUID
//         let handle: String
//         let hasVideo: Bool
//         let displayName: String?
//     }
//
//     // MARK: - Dependencies
//
//     private let system: CallSystemBridge
//     private let webrtc: WebRTCEngine
//
//     var events: AsyncStream<Event> { eventStream }
//     private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
//
//     // MARK: - Monal-style call state
//
//     private struct ActiveCall {
//         var uuid: UUID
//         var handle: String
//         var hasVideo: Bool
//
//         var remoteSdpSet: Bool
//         var audioActivated: Bool
//
//         var phase: Phase
//         var timers: Timers
//     }
//
//     private enum Phase {
//         case idle
//         case discovering
//         case ringing
//         case connecting
//         case connected
//         case finished
//     }
//
//     private struct Timers {
//         var discovering: CancelableTimer = .init()
//         var ringing: CancelableTimer = .init()
//         var connecting: CancelableTimer = .init()
//
//         mutating func cancelAll() {
//             discovering.cancel()
//             ringing.cancel()
//             connecting.cancel()
//         }
//     }
//
//     private var active: ActiveCall?
//
//     // MARK: - Init wiring
//
//     init(system: CallSystemBridge, webrtc: WebRTCEngine) {
//         self.system = system
//         self.webrtc = webrtc
//
//         Task {
//             for await event in system.events {
//                 await self.handle(event)
//             }
//         }
//
//         Task {
//             for await event in webrtc.events {
//                 self.eventContinuation.yield(.webrtc(event))
//             }
//         }
//     }
//
//     // MARK: - External commands (from TCA)
//
//     func startOutgoing(_ cmd: StartOutgoing) async {
//         guard active == nil else {
//             // Monal: if busy, TCA should send "busy" to second caller.
//             // Here we just ask system to end the new call attempt.
//             system.endCall(uuid: cmd.uuid)
//             return
//         }
//
//         active = ActiveCall(
//             uuid: cmd.uuid,
//             handle: cmd.handle,
//             hasVideo: cmd.hasVideo,
//             remoteSdpSet: false,
//             audioActivated: false,
//             phase: .discovering,
//             timers: .init()
//         )
//
//         system.startOutgoing(uuid: cmd.uuid, handle: cmd.handle, hasVideo: cmd.hasVideo)
//
//         // Monal-style: after sending JMI propose, start discovering timeout.
//         scheduleDiscoveringTimeout(uuid: cmd.uuid, seconds: 30)
//     }
//
//     func reportIncoming(_ cmd: ReportIncoming) async {
//         guard active == nil else {
//             // Busy: do not report another incoming call.
//             // TCA must send "busy" via signaling.
//             return
//         }
//
//         active = ActiveCall(
//             uuid: cmd.uuid,
//             handle: cmd.handle,
//             hasVideo: cmd.hasVideo,
//             remoteSdpSet: false,
//             audioActivated: false,
//             phase: .ringing,
//             timers: .init()
//         )
//
//         system.reportIncoming(uuid: cmd.uuid, handle: cmd.handle, hasVideo: cmd.hasVideo, displayName: cmd.displayName)
//
//         // Monal-style: ringing timeout once we are in ringing state.
//         scheduleRingingTimeout(uuid: cmd.uuid, seconds: 45)
//     }
//
//     /// Called by TCA when it has ICE servers ready and is ready to start media.
//     func startWebRTC(uuid: UUID, iceServers: [RTCIceServer]) async throws {
//         guard let active, active.uuid == uuid else { return }
//         try webrtc.start(uuid: uuid, hasVideo: active.hasVideo, iceServers: iceServers)
//     }
//
//     /// Called by TCA after signaling says "start offer now" (e.g., after proceed).
//     func makeOffer(uuid: UUID) async {
//         guard let active, active.uuid == uuid else { return }
//         activeCancelDiscovering()
//         scheduleConnectingTimeout(uuid: uuid, seconds: 15)
//         webrtc.makeOffer(uuid: uuid)
//         setPhase(.connecting)
//     }
//
//     /// Called by TCA when remote offer arrived and we are ready to answer.
//     func makeAnswer(uuid: UUID) async {
//         guard let active, active.uuid == uuid else { return }
//         scheduleConnectingTimeout(uuid: uuid, seconds: 15)
//         webrtc.makeAnswer(uuid: uuid)
//         setPhase(.connecting)
//     }
//
//     /// Called by TCA when remote SDP arrived (offer or answer).
//     func applyRemoteSdp(uuid: UUID, type: String, sdp: String) async {
//         guard let active, active.uuid == uuid else { return }
//         webrtc.setRemoteSdp(uuid: uuid, type: type, sdp: sdp)
//         self.active?.remoteSdpSet = true
//     }
//
//     /// Called by TCA on incoming remote ICE.
//     /// ICE queue is inside engine, so we can forward immediately.
//     func applyRemoteIce(uuid: UUID, sdpMid: String, mLine: Int32, candidate: String) async {
//         guard let active, active.uuid == uuid else { return }
//         webrtc.addRemoteIce(uuid: uuid, sdpMid: sdpMid, mLine: mLine, candidate: candidate)
//     }
//
//     func end(uuid: UUID) async {
//         guard let active, active.uuid == uuid else { return }
//         finish(uuid: uuid)
//         system.endCall(uuid: uuid)
//         eventContinuation.yield(.ended(uuid: uuid))
//     }
//
//     // MARK: - System events (from CallSystemBridge)
//
//     private func handle(_ event: CallSystemEvent) async {
//         switch event {
//         case .incomingPush(let payload):
//             eventContinuation.yield(.incomingPush(payload: payload))
//
//         case .callKitAnswer(let uuid):
//             guard let active, active.uuid == uuid else { return }
//             activeCancelRinging()
//             scheduleConnectingTimeout(uuid: uuid, seconds: 15)
//             eventContinuation.yield(.answered(uuid: uuid))
//             setPhase(.connecting)
//
//         case .callKitEnd(let uuid):
//             guard let active, active.uuid == uuid else { return }
//             finish(uuid: uuid)
//             eventContinuation.yield(.ended(uuid: uuid))
//
//         case .callKitAudioActivated(let session):
//             webrtc.callKitDidActivateAudio(session)
//             active?.audioActivated = true
//
//         case .callKitAudioDeactivated(let session):
//             webrtc.callKitDidDeactivateAudio(session)
//             active?.audioActivated = false
//
//         case .callKitReset:
//             // Reset: stop everything hard.
//             if let active {
//                 webrtc.stop(uuid: active.uuid)
//             }
//             active = nil
//         }
//     }
//
//     // MARK: - Timeouts (Monal numbers)
//
//     private func scheduleDiscoveringTimeout(uuid: UUID, seconds: TimeInterval) {
//         active?.timers.discovering.schedule(after: seconds) { [weak self] in
//             self?.eventContinuation.yield(.timeoutDiscovering(uuid: uuid))
//         }
//     }
//
//     private func scheduleRingingTimeout(uuid: UUID, seconds: TimeInterval) {
//         active?.timers.ringing.schedule(after: seconds) { [weak self] in
//             self?.eventContinuation.yield(.timeoutRinging(uuid: uuid))
//         }
//     }
//
//     private func scheduleConnectingTimeout(uuid: UUID, seconds: TimeInterval) {
//         active?.timers.connecting.schedule(after: seconds) { [weak self] in
//             self?.eventContinuation.yield(.timeoutConnecting(uuid: uuid))
//         }
//     }
//
//     private func activeCancelDiscovering() {
//         active?.timers.discovering.cancel()
//     }
//
//     private func activeCancelRinging() {
//         active?.timers.ringing.cancel()
//     }
//
//     // MARK: - Phase & finish
//
//     private func setPhase(_ phase: Phase) {
//         active?.phase = phase
//     }
//
//     private func finish(uuid: UUID) {
//         guard let active, active.uuid == uuid else { return }
//
//         self.active?.timers.cancelAll()
//         webrtc.stop(uuid: uuid)
//         self.active = nil
//     }
// }
//
// // MARK: - CancelableTimer used above
//
// final class CancelableTimer {
//     private var workItem: DispatchWorkItem?
//
//     func schedule(after seconds: TimeInterval, _ block: @escaping () -> Void) {
//         cancel()
//         let item = DispatchWorkItem(block: block)
//         workItem = item
//         DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
//     }
//
//     func cancel() {
//         workItem?.cancel()
//         workItem = nil
//     }
// }
