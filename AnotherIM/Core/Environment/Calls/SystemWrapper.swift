import another_logger_swift
import AVFoundation
import CallKit
import Foundation

final actor SystemCallWrapper {
    private let logger: LogSink

    var events: AsyncStream<SystemCallWrapper.Event> { eventStream }
    private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: SystemCallWrapper.Event.self, bufferingPolicy: .unbounded)

    private lazy var callKitDelegate: CallKitProviderDelegate = .init(
        wrapper: self,
        logger: logger.scoped("callkitProviderDelegate", nil)
    )

    // private let provider: CXProvider
    private var providerConfig: CXProviderConfiguration = {
        let conf = CXProviderConfiguration()
        conf.includesCallsInRecents = false
        conf.supportsVideo = true
        conf.maximumCallGroups = 1
        conf.maximumCallsPerCallGroup = 1
        conf.supportedHandleTypes = [.generic]
        return conf
    }()

    private lazy var provider: CXProvider = {
        let provider = CXProvider(configuration: providerConfig)
        provider.setDelegate(callKitDelegate, queue: nil)
        return provider
    }()

    @MainActor
    private let callController = CXCallController()

    init(logger: LogSink) {
        self.logger = logger
    }
}

// MARK: - Public
extension SystemCallWrapper {
    func reportOutgoing(call: Call) {
        let startCallAction = CXStartCallAction(
            call: call.callId,
            handle: .init(type: .generic, value: call.name)
        )
        startCallAction.isVideo = call.media == .video
        startCallAction.contactIdentifier = call.peer
        let transaction = CXTransaction(action: startCallAction)
        logger.log("", .debug, "prepare outgoing call transaction for \(call.callId)", nil, nil)
        Task { @MainActor in
            do {
                try await callController.request(transaction)
            } catch {
                logger.log("", .error, "outgoing call transaction failed", ["error": "\(error)"], nil)
            }
        }
    }
}

// MARK: - CallKit delegate
final class CallKitProviderDelegate: NSObject, CXProviderDelegate {
    let logger: LogSink
    weak var wrapper: SystemCallWrapper?

    init(wrapper: SystemCallWrapper, logger: LogSink) {
        self.logger = logger
        self.wrapper = wrapper
        super.init()
    }

    func provider(_: CXProvider, perform action: CXStartCallAction) {
        let callId = action.callUUID

        // Task { @MainActor in
        //     let ack = await core.ackForCallKitAction(.start(callId))
        //
        //     switch ack {
        //     case .fulfill:
        //         await webRtc?.startOutgoing(callId: callId)
        //
        //         guard let offer = await webRtc?.createLocalOffer(callId: callId) else {
        //             await core.notifyTransportState(callId: callId, state: .failed)
        //             action.fail()
        //             return
        //         }
        //
        //         Task {
        //             await core.emit(.signallingLocalSdp(callId, offer))
        //         }
        //
        //         action.fulfill()
        //
        //     case .fail:
        //         action.fail()
        //     }
        // }
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        let callId = action.callUUID
        // pendingAnswerActions[callId] = action

        // Task {
        //     let ack = await core.ackForCallKitAction(.start(callId))
        //
        //     switch ack {
        //     case .fulfill:
        //         // Start WebRTC immediately (camera starts right away).
        //         await webRtc?.startOutgoing(callId: callId)
        //
        //         // Report "connecting" and fulfill action (Monal-style: accept quickly).
        //         apply(.reportOutgoingConnecting(callId))
        //
        //     case .fail:
        //         pendingAnswerActions[callId] = nil
        //         action.fail()
        //     }
        // }
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        let callId = action.callUUID
        // ackAndComplete(action, dto: .end(callId), needsAudioSession: false)
    }

    func provider(_: CXProvider, didActivate audioSession: AVAudioSession) {
        print(audioSession)
        // webRtc?.didActivateCallKitAudioSession(audioSession)
    }

    func provider(_: CXProvider, didDeactivate audioSession: AVAudioSession) {
        print(audioSession)
        // webRtc?.didDeactivateCallKitAudioSession(audioSession)
    }

    func providerDidReset(_: CXProvider) {
        // There usually: reset internal state, end calls, etc.
    }

    func provider(_: CXProvider, timedOutPerforming _: CXAction) {
        // after timeout fullfil/fail is no usable anymore. There we need close call
    }

    private func configureWebRtcAudioSession() {
        // Use RTCAudioSession to avoid AVAudioSession fights with WebRTC.
        // RTCDispatcher.dispatchAsync(on: .typeAudioSession) {
        //     let audioSession = RTCAudioSession.sharedInstance()
        //     audioSession.lockForConfiguration()
        //     defer { audioSession.unlockForConfiguration() }
        //
        //     do {
        //         try audioSession.setConfiguration(RTCAudioSessionConfiguration.webRTC())
        //     } catch {
        //         // Intentionally ignore; CallKit will still proceed.
        //     }
        // }
    }
}

// MARK: - Events
extension SystemCallWrapper {
    enum Event: Sendable {
        case temp
        // case startCallReported(CallID)
        // case localSdpGenerated(SdpDTO)
        // case localIceGenerated(IceCandidateDTO)
    }
}

// MARK: - CallKit delegate
// @MainActor
// extension SystemIngress: @preconcurrency CXProviderDelegate {
// }

// enum CallEvent: Sendable {
//     case startCallReported(CallID)
//     case localSdpGenerated(SdpDTO)
//     case localIceGenerated(IceCandidateDTO)
// }
//
// final actor CallService {
//     var events: AsyncStream<CallEvent> { eventStream }
//     private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: CallEvent.self, bufferingPolicy: .unbounded)
//
//     private let providerDelegate: ProviderDelegateWrapper
//     private let callController: CXCallController
//     private let webrtc: WebRTCWrapper
//
//     private var callVideoHandle: CallVideoHandle?
//
//     init() {
//         let providerConfig = CXProviderConfiguration()
//         providerConfig.includesCallsInRecents = false
//         providerConfig.supportsVideo = true
//         providerConfig.maximumCallGroups = 1
//         providerConfig.maximumCallsPerCallGroup = 1
//         providerConfig.supportedHandleTypes = [.generic, .emailAddress]
//
//         provider = CXProvider(configuration: providerConfig)
//         providerDelegate = ProviderDelegateWrapper()
//
//         callController = CXCallController()
//         webrtc = WebRTCWrapper()
//
//         // pushRegistry = PKPushRegistry(queue: .main)
//         // pushRegistry.delegate = self
//         // pushRegistry.desiredPushTypes = [.voIP]
//     }
//
//     func setCallVideoHandle(_ handle: CallVideoHandle) {
//         callVideoHandle = handle
//     }
//
//     func getCallVideoHandle() -> CallVideoHandle? {
//         callVideoHandle
//     }
//
//     func engage() {
//         providerDelegate.service = self
//         provider.setDelegate(providerDelegate, queue: nil)
//         Task {
//             await webrtc.setService(service: self)
//         }
//     }
//
//     func startOutgoing(call: Call) {
//         let handle = CXHandle(type: .generic, value: call.name)
//         let action = CXStartCallAction(call: call.callId, handle: handle)
//         action.isVideo = call.media == .video
//         let transaction = CXTransaction(action: action)
//
//         callController.request(transaction) { _ in }
//     }
//
//     func startReported(callId: CallID) {
//         eventContinuation.yield(.startCallReported(callId))
//     }
//
//     func webRtcBeginOutgoing(callId: CallID, video: Bool) {
//         Task {
//             try? await webrtc.startOutgoing(video: video)
//         }
//         print(callId, video)
//     }
//
//     func webRtcTracksReady(withVideo: Bool) {
//         print(withVideo)
//     }
//
//     func bindVideoBridge() async {
//         guard let handle = callVideoHandle else { return }
//
//         await handle.bind(
//             { [weak self] kind, view in
//                 guard let self else { return }
//                 Task { await self.webrtcAttach(kind: kind, view: view) }
//             },
//             { [weak self] kind, view in
//                 guard let self else { return }
//                 Task { await self.webrtcDetach(kind: kind, view: view) }
//             }
//         )
//     }
//
//     func unbindVideoBridge() async {
//         guard let handle = callVideoHandle else { return }
//         await handle.unbind()
//     }
//
//     func webrtcAttach(kind: CallVideoKind, view: RTCMTLVideoView) async {
//         await webrtc.attachRenderer(kind: kind, view: view)
//     }
//
//     func webrtcDetach(kind: CallVideoKind, view: RTCMTLVideoView) async {
//         await webrtc.detachRenderer(kind: kind, view: view)
//     }
// }
