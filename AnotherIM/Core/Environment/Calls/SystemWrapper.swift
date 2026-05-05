import another_logger_swift
import AVFoundation
import CallKit
import Foundation

// CallKit transaction errors (CXCallController.requestTransaction):
// NSError domain: CXErrorDomainRequestTransaction
// (often logged as "com.apple.CallKit.error.requesttransaction").
// Codes = CXErrorCodeRequestTransactionError:
// 0   Unknown
// 1   Unentitled (missing entitlement)
// 2   UnknownCallProvider (provider not found/invalidated)
// 3   EmptyTransaction (no actions in CXTransaction)
// 4   UnknownCallUuid (UUID not known to CallKit)
// 5   CallUuidAlreadyExists (duplicate UUID)
// 6   InvalidAction (action invalid for current call state)
// 7   MaximumCallGroupsReached (call group limit)
// 8   CallIsProtected (restricted/protected call)

final actor SystemCallWrapper {
    private let logger: LogSink

    var events: AsyncStream<SystemCallWrapper.Event> {
        eventStream
    }

    private let (eventStream, eventContinuation) = AsyncStream.makeStream(of: SystemCallWrapper.Event.self, bufferingPolicy: .unbounded)

    private lazy var callKitDelegate: CallKitProviderDelegate = .init(
        wrapper: self,
        logger: logger.scoped("providerDelegate", nil)
    )

    private var providerConfig: CXProviderConfiguration = {
        let conf = CXProviderConfiguration()
        conf.includesCallsInRecents = false
        conf.supportsVideo = true
        conf.maximumCallGroups = 1
        conf.maximumCallsPerCallGroup = 1
        conf.supportedHandleTypes = [.generic]
        return conf
    }()

    private lazy var provider: CXProvider = .init(configuration: providerConfig)

    @MainActor
    private let callController = CXCallController()

    init(logger: LogSink) {
        self.logger = logger
        Task { await engage() }
    }

    private func engage() {
        provider.setDelegate(callKitDelegate, queue: nil)
    }
}

extension SystemCallWrapper {
    func reportOutgoing(call: Call) {
        let startCallAction = CXStartCallAction(
            call: call.callId,
            handle: .init(type: .generic, value: call.name)
        )
        startCallAction.isVideo = call.media == .video
        startCallAction.contactIdentifier = call.peer
        let transaction = CXTransaction(action: startCallAction)
        logger.log("provider", .debug, "prepare outgoing call transaction for \(call.callId)", nil, nil)
        Task { @MainActor in
            do {
                try await callController.request(transaction)
            } catch {
                logger.log("provider", .error, "outgoing call transaction failed", ["error": "\(error)"], nil)
            }
        }
    }

    func endCall(call: Call) {
        let endCallAction = CXEndCallAction(call: call.callId)
        let transaction = CXTransaction(action: endCallAction)
        logger.log("provider", .debug, "end call transaction for \(call.callId)", nil, nil)

        Task { @MainActor in
            do {
                try await callController.request(transaction)
                await self.endCallRequested(call.callId)
            } catch {
                let reason = String(describing: error)
                logger.log("provider", .error, "end call transaction failed", ["error": reason], nil)
                await self.endCallRequestFailed(call.callId, reason)
            }
        }
    }

    func reportIncoming(call: Call) {
        let callUpdate = CXCallUpdate()
        callUpdate.remoteHandle = CXHandle(type: .generic, value: call.name)
        callUpdate.hasVideo = call.media == .video

        Task {
            do {
                try await provider.reportNewIncomingCall(with: call.callId, update: callUpdate)
                incomingCallReported(call.callId)
            } catch {
                let reason = String(describing: error)
                logger.log("provider", .error, "report incoming call failed", ["error": reason], nil)
                incomingCallReportFailed(call.callId, reason)
            }
        }
    }
}

private extension SystemCallWrapper {
    func startCallReported(_ callId: UUID, _ success: Bool) {
        logger.log("provider", .debug, "reported start call with success: \(success)", nil, nil)

        if success {
            eventContinuation.yield(.startCallReported(callId))
        } else {
            eventContinuation.yield(.startCallReportFailed(callId, "provider rejected start action"))
        }
    }

    func startCallReportFailed(_ callId: UUID, _ reason: String) {
        eventContinuation.yield(.startCallReportFailed(callId, reason))
    }

    func incomingCallReported(_ callId: UUID) {
        eventContinuation.yield(.incomingCallReported(callId))
    }

    func incomingCallReportFailed(_ callId: UUID, _ reason: String) {
        eventContinuation.yield(.incomingCallReportFailed(callId, reason))
    }

    func endCallRequested(_ callId: UUID) {
        eventContinuation.yield(.endCallRequested(callId))
    }

    func endCallRequestFailed(_ callId: UUID, _ reason: String) {
        eventContinuation.yield(.endCallRequestFailed(callId, reason))
    }

    func audioSessionStateChanged(isActive: Bool) {
        if isActive {
            eventContinuation.yield(.audioSessionActivated)
        } else {
            eventContinuation.yield(.audioSessionDeactivated)
        }
    }

    func callEnded(_ callId: UUID) {
        eventContinuation.yield(.callEnded(callId))
    }

    func callAnswerReported(_ callId: UUID) {
        eventContinuation.yield(.callAnswered(callId))
    }

    func providerReset() {
        eventContinuation.yield(.providerReset)
    }

    func actionTimedOut(_ callId: UUID) {
        eventContinuation.yield(.actionTimedOut(callId))
    }
}

final class CallKitProviderDelegate: NSObject, CXProviderDelegate {
    let logger: LogSink
    weak var wrapper: SystemCallWrapper?

    init(wrapper: SystemCallWrapper, logger: LogSink) {
        self.logger = logger
        self.wrapper = wrapper
        super.init()
    }

    func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        let callId = action.callUUID
        logger.log("", .debug, "perform start call action for \(callId)", nil, nil)

        action.fulfill()
        provider.reportOutgoingCall(
            with: callId,
            startedConnectingAt: Date()
        )

        guard let wrapper else { return }
        Task {
            await wrapper.startCallReported(callId, true)
        }
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        let callId = action.callUUID
        action.fulfill()
        logger.log("", .debug, "callkit call answered for \(callId)", nil, nil)

        guard let wrapper else { return }
        Task {
            await wrapper.callAnswerReported(callId)
        }
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        let callId = action.callUUID
        logger.log("", .debug, "perform end call action for \(callId)", nil, nil)
        action.fulfill()

        guard let wrapper else { return }
        Task {
            await wrapper.callEnded(callId)
        }
    }

    func provider(_: CXProvider, didActivate _: AVAudioSession) {
        logger.log("", .debug, "audio session activated", nil, nil)
        guard let wrapper else { return }
        Task {
            await wrapper.audioSessionStateChanged(isActive: true)
        }
    }

    func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        logger.log("", .debug, "audio session deactivated", nil, nil)
        guard let wrapper else { return }
        Task {
            await wrapper.audioSessionStateChanged(isActive: false)
        }
    }

    func providerDidReset(_: CXProvider) {
        logger.log("", .error, "provider did reset", nil, nil)
        guard let wrapper else { return }
        Task {
            await wrapper.providerReset()
        }
    }

    func provider(_: CXProvider, timedOutPerforming action: CXAction) {
        logger.log("", .error, "provider action timed out", ["action": "\(type(of: action))"], nil)
        guard let callId = callId(from: action) else { return }
        guard let wrapper else { return }

        Task {
            await wrapper.actionTimedOut(callId)
        }
    }

    private func callId(from action: CXAction) -> UUID? {
        if let action = action as? CXStartCallAction { return action.callUUID }
        if let action = action as? CXAnswerCallAction { return action.callUUID }
        if let action = action as? CXEndCallAction { return action.callUUID }
        return nil
    }
}

extension SystemCallWrapper {
    enum Event {
        case startCallReported(UUID)
        case startCallReportFailed(UUID, String)

        case incomingCallReported(UUID)
        case incomingCallReportFailed(UUID, String)

        case endCallRequested(UUID)
        case endCallRequestFailed(UUID, String)

        case audioSessionActivated
        case audioSessionDeactivated

        case callEnded(UUID)
        case callAnswered(UUID)

        case providerReset
        case actionTimedOut(UUID)
    }
}
