import AVFoundation
import CallKit
import Foundation

enum CallEvent: Sendable {
    case startCallReported(CallID)
}

final actor CallService {
    var events: AsyncStream<CallEvent> { eventStream }
    private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: CallEvent.self, bufferingPolicy: .unbounded)

    private let provider: CXProvider
    private let providerDelegate: ProviderDelegateWrapper
    private let callController: CXCallController
    private let webrtc: WebRTCWrapper

    init() {
        let providerConfig = CXProviderConfiguration()
        providerConfig.includesCallsInRecents = false
        providerConfig.supportsVideo = true
        providerConfig.maximumCallGroups = 1
        providerConfig.maximumCallsPerCallGroup = 1
        providerConfig.supportedHandleTypes = [.generic, .emailAddress]

        provider = CXProvider(configuration: providerConfig)
        providerDelegate = ProviderDelegateWrapper()

        callController = CXCallController()
        webrtc = WebRTCWrapper()

        // pushRegistry = PKPushRegistry(queue: .main)
        // pushRegistry.delegate = self
        // pushRegistry.desiredPushTypes = [.voIP]
    }

    func engage() {
        providerDelegate.service = self
        provider.setDelegate(providerDelegate, queue: nil)
    }

    func startOutgoing(call: Call) {
        let handle = CXHandle(type: .generic, value: call.name)
        let action = CXStartCallAction(call: call.callId, handle: handle)
        action.isVideo = call.media == .video
        let transaction = CXTransaction(action: action)

        callController.request(transaction) { _ in }
    }

    func startReported(callId: CallID) {
        eventContinuation.yield(.startCallReported(callId))
    }

    func webRtcPrepare() {
        print("implement here")
    }
}
