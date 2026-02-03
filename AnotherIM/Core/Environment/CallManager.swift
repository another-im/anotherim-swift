import another_xmpp_swift
import AVFoundation
import CallKit
import Foundation
import SwiftUI

// MARK: - Lifecycle
final actor CallManager {
    private let callController: CXCallController
    private let callDelegate: CallDelegate
    private let provider: CXProvider

    init() {
        callController = .init()
        callDelegate = .init()

        let config = CXProviderConfiguration()
        config.includesCallsInRecents = true
        config.supportsVideo = true
        config.maximumCallsPerCallGroup = 1
        config.maximumCallGroups = 1
        config.supportedHandleTypes = [.generic, .emailAddress]
        provider = CXProvider(configuration: config)
        provider.setDelegate(callDelegate, queue: nil)
    }
}

// MARK: - Ops
private typealias ErrorHandler = @Sendable (NSError?) -> Void
extension CallManager {
    func reportOutgoingCall(jid: String, medium: CallMedium, nickname: String? = nil) {
        let handle = nickname != nil ?
            // swiftlint:disable:next force_unwrapping
            CXHandle(type: .generic, value: nickname!) : // force unwrap is safe here
            CXHandle(type: .emailAddress, value: jid)
        let uuid = UUID()

        let startCallAction = CXStartCallAction(call: uuid, handle: handle)
        startCallAction.isVideo = medium == .video

        let transaction = CXTransaction(action: startCallAction)
        requestTransaction(transaction, completionHandler: { _ in })
    }

    private func requestTransaction(_ transaction: CXTransaction, completionHandler: ErrorHandler?) {
        callController.request(transaction) { error in
            guard error == nil else {
                print("Error requesting transaction: \(error?.localizedDescription ?? "")")
                completionHandler?(error as NSError?)
                return
            }
            print("Requested transaction successfully")
            completionHandler?(nil)
        }
    }
}

// MARK: - Call provider delegate
class CallDelegate: NSObject, CXProviderDelegate, @unchecked Sendable {
    // func providerDidBegin(_: CXProvider) {}

    func providerDidReset(_: CXProvider) {}

    // func provider(_: CXProvider, execute _: CXTransaction) -> Bool {
    //     false
    // }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        let callUpdate = CXCallUpdate()
        callUpdate.remoteHandle = action.handle
        callUpdate.hasVideo = action.isVideo
        provider.reportCall(with: action.callUUID, updated: callUpdate)
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        action.fulfill()
    }

    // func provider(_: CXProvider, perform _: CXAnswerCallAction) {}
    //
    // func provider(_: CXProvider, perform _: CXEndCallAction) {}
    //
    // func provider(_: CXProvider, perform _: CXSetHeldCallAction) {}
    //
    // func provider(_: CXProvider, perform _: CXSetMutedCallAction) {}
    //
    // func provider(_: CXProvider, perform _: CXSetGroupCallAction) {}
    //
    // func provider(_: CXProvider, perform _: CXPlayDTMFCallAction) {}
    //
    // func provider(_: CXProvider, timedOutPerforming _: CXAction) {}
    //
    // func provider(_: CXProvider, didActivate _: AVAudioSession) {}
    //
    // func provider(_: CXProvider, didDeactivate _: AVAudioSession) {}
}
