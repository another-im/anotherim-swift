import AVFoundation
import CallKit
import Foundation

struct CallKitActionStore {
    private(set) var actions: [UUID: CXAction] = [:]

    var count: Int {
        actions.count
    }

    mutating func store(_ action: CXAction) {
        actions[action.uuid] = action
    }

    mutating func take(_ actionID: UUID) -> CXAction? {
        actions.removeValue(forKey: actionID)
    }

    mutating func removeAll() {
        actions.removeAll()
    }
}

final class CallKitController: NSObject, CXProviderDelegate, @unchecked Sendable {
    enum ActionKind: Hashable {
        case start
        case answer
        case end
        case mute
    }

    enum Event {
        case action(ActionKind, UUID, UUID)
        case mute(UUID, UUID, Bool)
        case transactionFailed(ActionKind, UUID, String)
        case actionTimedOut(ActionKind, UUID)
        case audioSession(Bool)
        case reset
    }

    private let provider: CXProvider
    private let controller = CXCallController()
    private let continuation: AsyncStream<Event>.Continuation
    private let lock = NSLock()
    private var actions = CallKitActionStore()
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

    func requestAnswer(_ call: Call) {
        request(CXTransaction(action: CXAnswerCallAction(call: call.id)), kind: .answer, callID: call.id)
    }

    func requestEnd(_ call: Call) {
        request(CXTransaction(action: CXEndCallAction(call: call.id)), kind: .end, callID: call.id)
    }

    func requestMute(_ call: Call, muted: Bool) {
        request(CXTransaction(action: CXSetMutedCallAction(call: call.id, muted: muted)), kind: .mute, callID: call.id)
    }

    func reportIncoming(_ call: Call) async throws {
        try await reportIncoming(callID: call.id, name: call.name, video: call.isVideo)
    }

    func reportIncoming(callID: UUID, name: String, video: Bool) async throws {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: name)
        update.localizedCallerName = name
        update.hasVideo = video

        try await provider.reportNewIncomingCall(with: callID, update: update)
    }

    func updateIncoming(_ call: Call) {
        let update = CXCallUpdate()
        update.remoteHandle = handle(for: call)
        update.localizedCallerName = call.name
        update.hasVideo = call.isVideo
        provider.reportCall(with: call.id, updated: update)
    }

    func reportConnected(_ call: Call) {
        guard call.direction == .outgoing else { return }
        provider.reportOutgoingCall(with: call.id, connectedAt: call.connectedAt ?? Date())
    }

    func reportEnded(_ call: Call, reason: CXCallEndedReason) {
        provider.reportCall(with: call.id, endedAt: call.finishedAt ?? Date(), reason: reason)
    }

    func reportEnded(callID: UUID, reason: CXCallEndedReason) {
        provider.reportCall(with: callID, endedAt: Date(), reason: reason)
    }

    func complete(_ actionID: UUID, success: Bool) {
        let action = takeAction(actionID)
        if success {
            action?.fulfill()
        } else {
            action?.fail()
        }
    }

    func provider(_: CXProvider, perform action: CXStartCallAction) {
        provider.reportOutgoingCall(with: action.callUUID, startedConnectingAt: Date())
        store(action)
        continuation.yield(.action(.start, action.callUUID, action.uuid))
    }

    func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        store(action)
        continuation.yield(.action(.answer, action.callUUID, action.uuid))
    }

    func provider(_: CXProvider, perform action: CXEndCallAction) {
        store(action)
        continuation.yield(.action(.end, action.callUUID, action.uuid))
    }

    func provider(_: CXProvider, perform action: CXSetMutedCallAction) {
        store(action)
        continuation.yield(.mute(action.callUUID, action.uuid, action.isMuted))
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
        _ = takeAction(action.uuid)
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

    private func store(_ action: CXAction) {
        guard action is CXCallAction else { return }
        lock.locked {
            actions.store(action)
        }
    }

    private func takeAction(_ actionID: UUID) -> CXAction? {
        lock.locked {
            actions.take(actionID)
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
