import AVFoundation
import CallKit
import Foundation

final class CallKitController: NSObject, CXProviderDelegate, @unchecked Sendable {
    enum ActionKind: Hashable {
        case start
        case answer
        case end
        case mute
    }

    enum Event {
        case action(ActionKind, UUID)
        case mute(UUID, Bool)
        case transactionFailed(ActionKind, UUID, String)
        case actionTimedOut(ActionKind, UUID)
        case audioSession(Bool)
        case reset
    }

    private struct ActionKey: Hashable {
        let kind: ActionKind
        let callID: UUID
    }

    private let provider: CXProvider
    private let controller = CXCallController()
    private let continuation: AsyncStream<Event>.Continuation
    private let lock = NSLock()
    private var actions: [ActionKey: CXAction] = [:]
    let events: AsyncStream<Event>

    override init() {
        let configuration = CXProviderConfiguration()
        configuration.includesCallsInRecents = false
        configuration.maximumCallGroups = 1
        configuration.maximumCallsPerCallGroup = 1
        configuration.supportedHandleTypes = [.generic]
        configuration.supportsVideo = true

        provider = CXProvider(configuration: configuration)
        let stream = AsyncStream.makeStream(of: Event.self, bufferingPolicy: .unbounded)
        events = stream.stream
        continuation = stream.continuation
        super.init()
        provider.setDelegate(self, queue: .main)
    }

    func requestStart(_ call: Call) {
        let action = CXStartCallAction(call: call.id, handle: handle(for: call))
        action.isVideo = call.isVideo
        action.contactIdentifier = call.peer.rawValue
        request(CXTransaction(action: action), kind: .start, callID: call.id)
    }

    func requestEnd(_ call: Call) {
        request(CXTransaction(action: CXEndCallAction(call: call.id)), kind: .end, callID: call.id)
    }

    func requestMute(_ call: Call, muted: Bool) {
        request(CXTransaction(action: CXSetMutedCallAction(call: call.id, muted: muted)), kind: .mute, callID: call.id)
    }

    func reportIncoming(_ call: Call) async throws {
        let update = CXCallUpdate()
        update.remoteHandle = handle(for: call)
        update.localizedCallerName = call.name
        update.hasVideo = call.isVideo

        try await provider.reportNewIncomingCall(with: call.id, update: update)
    }

    func reportConnected(_ call: Call) {
        guard call.direction == .outgoing else { return }
        provider.reportOutgoingCall(with: call.id, connectedAt: call.connectedAt ?? Date())
    }

    func reportEnded(_ call: Call, reason: CXCallEndedReason) {
        provider.reportCall(with: call.id, endedAt: call.finishedAt ?? Date(), reason: reason)
    }

    func complete(_ kind: ActionKind, callID: UUID, success: Bool) {
        let action = takeAction(kind, callID: callID)
        if success {
            action?.fulfill()
        } else {
            action?.fail()
        }
    }

    func provider(_: CXProvider, perform action: CXStartCallAction) {
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        store(action, kind: .start)
        continuation.yield(.action(.start, action.callUUID))
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        store(action, kind: .answer)
        continuation.yield(.action(.answer, action.callUUID))
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        store(action, kind: .end)
        continuation.yield(.action(.end, action.callUUID))
    }

    func provider(_: CXProvider, perform action: CXSetMutedCallAction) {
        store(action, kind: .mute)
        continuation.yield(.mute(action.callUUID, action.isMuted))
    }

    func provider(_: CXProvider, perform action: CXSetHeldCallAction) {
        action.fail()
    }

    func provider(_: CXProvider, perform action: CXPlayDTMFCallAction) {
        action.fail()
    }

    func provider(_: CXProvider, perform action: CXSetGroupCallAction) {
        action.fail()
    }

    func provider(_: CXProvider, didActivate _: AVAudioSession) {
        continuation.yield(.audioSession(true))
    }

    func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        continuation.yield(.audioSession(false))
    }

    func providerDidReset(_: CXProvider) {
        lock.locked {
            actions.removeAll()
        }
        continuation.yield(.reset)
    }

    func provider(_: CXProvider, timedOutPerforming action: CXAction) {
        guard let callAction = action as? CXCallAction else { return }
        let kind: ActionKind
        switch action {
        case is CXStartCallAction:
            kind = .start

        case is CXAnswerCallAction:
            kind = .answer

        case is CXEndCallAction:
            kind = .end

        case is CXSetMutedCallAction:
            kind = .mute

        default:
            return
        }
        _ = takeAction(kind, callID: callAction.callUUID)
        continuation.yield(.actionTimedOut(kind, callAction.callUUID))
    }

    private func request(_ transaction: CXTransaction, kind: ActionKind, callID: UUID) {
        let continuation = continuation
        controller.request(transaction) { error in
            guard let error else { return }
            continuation.yield(.transactionFailed(kind, callID, String(describing: error)))
        }
    }

    private func handle(for call: Call) -> CXHandle {
        CXHandle(type: .generic, value: call.name)
    }

    private func store(_ action: CXAction, kind: ActionKind) {
        guard let callAction = action as? CXCallAction else { return }
        lock.locked {
            actions[ActionKey(kind: kind, callID: callAction.callUUID)] = action
        }
    }

    private func takeAction(_ kind: ActionKind, callID: UUID) -> CXAction? {
        lock.locked {
            actions.removeValue(forKey: ActionKey(kind: kind, callID: callID))
        }
    }
}

private extension NSLock {
    func locked<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
