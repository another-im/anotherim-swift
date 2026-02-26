import another_logger_swift
import AVFoundation
import CallKit
import Foundation

/// CallKit transaction errors (CXCallController.requestTransaction):
/// NSError domain: CXErrorDomainRequestTransaction
/// (often logged as "com.apple.CallKit.error.requesttransaction").
/// Codes = CXErrorCodeRequestTransactionError:
/// 0   Unknown
/// 1   Unentitled (missing entitlement)
/// 2   UnknownCallProvider (provider not found/invalidated)
/// 3   EmptyTransaction (no actions in CXTransaction)
/// 4   UnknownCallUuid (UUID not known to CallKit)
/// 5   CallUuidAlreadyExists (duplicate UUID)
/// 6   InvalidAction (action invalid for current call state)
/// 7   MaximumCallGroupsReached (call group limit)
/// 8   CallIsProtected (restricted/protected call)

final actor SystemCallWrapper {
    private let logger: LogSink

    var events: AsyncStream<SystemCallWrapper.Event> { eventStream }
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

    private lazy var provider: CXProvider = {
        let provider = CXProvider(configuration: providerConfig)
        return provider
    }()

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
            } catch {
                logger.log("provider", .error, "end call transaction failed", ["error": "\(error)"], nil)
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
            } catch {
                logger.log("provider", .error, "report incoming call failed!", ["error": "\(error)"], nil)
            }
        }
    }
}

// MARK: - Private
private extension SystemCallWrapper {
    func startCallReported(_ callId: UUID, _ success: Bool) {
        logger.log("provider", .debug, "reported start call with success: \(success)", nil, nil)
        if success {
            eventContinuation.yield(.startCallReported(callId))
        }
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

    func callAnswerReported() {
        eventContinuation.yield(.callAnswered)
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
        logger.log("", .debug, "perform start call action for \(callId)", nil, nil)
        action.fulfill()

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
            await wrapper.callAnswerReported()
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
        // There usually: reset internal state, end calls, etc.
    }

    func provider(_: CXProvider, timedOutPerforming _: CXAction) {
        // after timeout fullfil/fail is no usable anymore. There we need close call
    }
}

// MARK: - Events
extension SystemCallWrapper {
    enum Event: Sendable {
        case startCallReported(UUID)
        case audioSessionActivated
        case audioSessionDeactivated
        case callEnded(UUID)
        case callAnswered
    }
}
