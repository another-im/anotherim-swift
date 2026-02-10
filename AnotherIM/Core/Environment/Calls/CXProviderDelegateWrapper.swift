import AVFoundation
import CallKit
import Foundation

// MARK: - CallKit delegate
final class ProviderDelegateWrapper: NSObject, CXProviderDelegate {
    weak var service: CallService?

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: .now)

        guard let service = service else {
            action.fail()
            return
        }
        let callId = action.callUUID

        Task { await service.startReported(callId: callId) }
        action.fulfill()
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        print(action)
        // let callId = action.callUUID
        // pendingAnswerActions[callId] = action
        //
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
        print(action)
        // let callId = action.callUUID
        // ackAndComplete(action, dto: .end(callId), needsAudioSession: false)
    }

    func provider(_: CXProvider, didActivate session: AVAudioSession) {
        // webRtc?.didActivateCallKitAudioSession(audioSession)
        print(session)
    }

    func provider(_: CXProvider, didDeactivate session: AVAudioSession) {
        print(session)
        // webRtc?.didDeactivateCallKitAudioSession(audioSession)
    }

    func providerDidReset(_: CXProvider) {
        // There usually: reset internal state, end calls, etc.
    }

    func provider(_: CXProvider, timedOutPerforming _: CXAction) {
        // after timeout fullfil/fail is no usable anymore. There we need close call
    }

    private func configureWebRtcAudioSession() {
        // // Use RTCAudioSession to avoid AVAudioSession fights with WebRTC.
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
