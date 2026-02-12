// import AVFoundation
// import Foundation
// import WebRTC
//
// // MARK: - DTO
// struct SdpDTO: Sendable {
//     enum Kind: String, Sendable {
//         case offer
//         case answer
//     }
//
//     let kind: Kind
//     let sdp: String
//
//     static func fromRTC(_ descr: RTCSessionDescription) -> SdpDTO {
//         SdpDTO(
//             kind: descr.type == .offer ? .offer : .answer,
//             sdp: descr.sdp
//         )
//     }
//
//     func toRTC() -> RTCSessionDescription {
//         let type: RTCSdpType = kind == .offer ? .offer : .answer
//         return RTCSessionDescription(type: type, sdp: sdp)
//     }
// }
//
// struct IceCandidateDTO: Sendable {
//     let sdp: String
//     let sdpMid: String?
//     let sdpMLineIndex: Int32
//
//     static func fromRTC(_ candidate: RTCIceCandidate) -> IceCandidateDTO {
//         IceCandidateDTO(
//             sdp: candidate.sdp,
//             sdpMid: candidate.sdpMid,
//             sdpMLineIndex: candidate.sdpMLineIndex
//         )
//     }
//
//     func toRTC() -> RTCIceCandidate {
//         RTCIceCandidate(sdp: sdp, sdpMLineIndex: sdpMLineIndex, sdpMid: sdpMid)
//     }
// }
//
// // MARK: - Events
// public enum WebRTCEvent: Sendable {
//     case some
// }
//
// // MARK: - Wrapper proto
// protocol WebRTCWrapperProtocol: Sendable {
//     func start(uuid: UUID, hasVideo: Bool, iceServers: [String]?) async throws
//
//     // var events: AsyncStream<WebRTCEvent> { get }
//
//     // func start(uuid: UUID, hasVideo: Bool, iceServers: [RTCIceServer]) throws
//     // func stop(uuid: UUID)
//     //
//     // func makeOffer(uuid: UUID)
//     // func makeAnswer(uuid: UUID)
//     //
//     // func setRemoteSdp(uuid: UUID, type: String, sdp: String)
//     // func addRemoteIce(uuid: UUID, sdpMid: String, mLine: Int32, candidate: String)
//     //
//     // func callKitDidActivateAudio(_ session: AVAudioSession)
//     // func callKitDidDeactivateAudio(_ session: AVAudioSession)
//     //
//     // func setMuted(_ muted: Bool)
//     // func setSpeaker(_ speaker: Bool)
//     //
//     // func startCaptureLocalVideo()
//     // func stopCaptureLocalVideo()
//     //
//     // func renderLocalVideo(to renderer: RTCVideoRenderer)
//     // func renderRemoteVideo(to renderer: RTCVideoRenderer)
// }
//
// struct CallConnection {
//     let id: UUID
//     let peerConnection: RTCPeerConnection
//     var pendingRemoteIce: [RTCIceCandidate]
// }
//
// final actor WebRTCWrapper: WebRTCWrapperProtocol {
//     static let shared = WebRTCWrapper()
//
//     private let factory: RTCPeerConnectionFactory
//     private let defaultIce = RTCIceServer(urlStrings: [
//         "stun:stun.l.google.com:19302",
//         "stun:stun.l.google.com:5349",
//         "stun:stun1.l.google.com:3478",
//         "stun:stun1.l.google.com:5349",
//         "stun:stun2.l.google.com:19302",
//         "stun:stun2.l.google.com:5349",
//         "stun:stun3.l.google.com:3478",
//         "stun:stun3.l.google.com:5349",
//         "stun:stun4.l.google.com:19302",
//         "stun:stun4.l.google.com:5349"
//     ])
//
//     private var connection: CallConnection?
//
//     private init() {
//         RTCInitializeSSL()
//         let videoEncoderFactory = RTCDefaultVideoEncoderFactory()
//         let videoDecoderFactory = RTCDefaultVideoDecoderFactory()
//         factory = RTCPeerConnectionFactory(
//             encoderFactory: videoEncoderFactory,
//             decoderFactory: videoDecoderFactory
//         )
//     }
//
//     func start(uuid _: UUID, hasVideo _: Bool, iceServers: [String]?) throws {
//         let servers: RTCIceServer
//         if let iceServers {
//             servers = RTCIceServer(urlStrings: iceServers)
//         } else {
//             servers = defaultIce
//         }
//
//         // var peerConnection = createPeerConnection(iceServers: servers)
//
//
// var peerConnection = WebRTCClient.createPeerConnection(iceServers: iceServers, forceRelay: forceRelay)
// if peerConnection == nil {
//     // try again with empty ice server list
//     DDLogError("Broken ice server list, retrying without any ice servers: \(String(describing: iceServers))")
//     peerConnection = WebRTCClient.createPeerConnection(iceServers: [], forceRelay: forceRelay)
//     guard peerConnection != nil else {
//         // this should never happen --> crash
//         unreachable("Could not create new RTCPeerConnection")
//     }
// }
//
// self.peerConnection = peerConnection!
// super.init()
//
// createMediaSenders(audioOnly: audioOnly)
// self.peerConnection.delegate = self
//
// if audioOnly {
//     mediaConstrains = [
//         kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
//         kRTCMediaConstraintsOfferToReceiveVideo: kRTCMediaConstraintsValueFalse
//     ]
// } else {
//     mediaConstrains = [
//         kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
//         kRTCMediaConstraintsOfferToReceiveVideo: kRTCMediaConstraintsValueTrue
//     ]
// }
// }
//
// func makeConnection() -> RTCPeerConnection {
//     let callUuid = UUID()

// try await withCheckedThrowingContinuation { continuation in
//     queue.async { [weak self] in
//         guard let self else { return }
//         self.stopLocked()
//
//         self.callUuid = uuid
//         self.remoteSdpSet = false
//         self.pendingRemoteIce.removeAll()
//
//         // Manual audio: enable only after CallKit didActivate.
//         let rtcSession = RTCAudioSession.sharedInstance()
//         rtcSession.useManualAudio = true
//         rtcSession.isAudioEnabled = false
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
//         let pc = WebRTCEngineCore.factory.peerConnection(
//             with: configuration,
//             constraints: constraints,
//             delegate: self
//         )
//         self.peerConnection = pc
//
//         let audioSource = WebRTCEngineCore.factory.audioSource(
//             with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil)
//         )
//         let audioTrack = WebRTCEngineCore.factory.audioTrack(with: audioSource, trackId: "audio0")
//         self.audioTrack = audioTrack
//         pc.add(audioTrack, streamIds: ["stream0"])
//
//         if hasVideo {
//             let source = WebRTCEngineCore.factory.videoSource()
//             self.localVideoSource = source
//
//             let track = WebRTCEngineCore.factory.videoTrack(with: source, trackId: "video0")
//             self.videoTrack = track
//             pc.add(track, streamIds: ["stream0"])
//
//             if let localRenderer = self.localRenderer {
//                 track.add(localRenderer)
//             }
//         }
//
//         continuation.resume()
//     }
// }
//         fatalError("heeeeelp")
//     }
// }
