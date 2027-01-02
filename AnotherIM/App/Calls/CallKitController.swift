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

/// The system's side of a call: `CXProvider` for what the system tells us
/// (answer, end, mute, the audio session) and `CXCallController` for what
/// we ask of it. Calls are named by `CallSnapshot.callKitID`; a VoIP push
/// reports one before the backend has seen the call, under a UUID the
/// model keeps until the `calls Incoming` arrives.
final class CallKitController: NSObject, CXProviderDelegate, CallKitReporting, @unchecked Sendable {
    enum ActionKind: Hashable {
        case start
        case answer
        case end
        case mute
    }

    enum Event {
        /// `(kind, callKitID, actionID)`; the action waits for `complete`.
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

    // MARK: - Requests

    /// a call starts as voice: the system hears of video once it is in play (`reportVideo`)
    func requestStart(_ call: CallSnapshot) {
        let action = CXStartCallAction(call: call.callKitID, handle: handle(for: call))
        action.isVideo = false
        action.contactIdentifier = call.peer.rawValue
        request(CXTransaction(action: action), kind: .start, callID: call.callKitID)
    }

    func requestAnswer(_ call: CallSnapshot) {
        request(CXTransaction(action: CXAnswerCallAction(call: call.callKitID)), kind: .answer, callID: call.callKitID)
    }

    func requestEnd(_ call: CallSnapshot) {
        requestEnd(callID: call.callKitID)
    }

    func requestEnd(callID: UUID) {
        request(CXTransaction(action: CXEndCallAction(call: callID)), kind: .end, callID: callID)
    }

    func requestMute(_ call: CallSnapshot, muted: Bool) {
        request(CXTransaction(action: CXSetMutedCallAction(call: call.callKitID, muted: muted)), kind: .mute, callID: call.callKitID)
    }

    // MARK: - Reports

    func reportIncoming(callID: UUID, name: String, video: Bool) async throws {
        let update = CXCallUpdate()
        update.remoteHandle = CXHandle(type: .generic, value: name)
        update.localizedCallerName = name
        update.hasVideo = video

        try await provider.reportNewIncomingCall(with: callID, update: update)
    }

    func updateIncoming(_ call: CallSnapshot, hasVideo: Bool) {
        let update = CXCallUpdate()
        update.remoteHandle = handle(for: call)
        update.localizedCallerName = call.systemName
        update.hasVideo = hasVideo
        provider.reportCall(with: call.callKitID, updated: update)
    }

    /// whether video is in play on the call now, either side's (`CallRules.callKitHasVideo`)
    func reportVideo(_ call: CallSnapshot, hasVideo: Bool) {
        let update = CXCallUpdate()
        update.hasVideo = hasVideo
        provider.reportCall(with: call.callKitID, updated: update)
    }

    func reportConnected(_ call: CallSnapshot) {
        guard call.direction == .outgoing else { return }
        provider.reportOutgoingCall(with: call.callKitID, connectedAt: call.connectedAt ?? Date())
    }

    func reportEnded(_ call: CallSnapshot, reason: CXCallEndedReason) {
        var endedAt = Date()
        if case .ended(let end) = call.phase { endedAt = end.at }
        provider.reportCall(with: call.callKitID, endedAt: endedAt, reason: reason)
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

    // MARK: - CXProviderDelegate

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

    // MARK: - Internals

    private func request(_ transaction: CXTransaction, kind: ActionKind, callID: UUID) {
        let continuation = continuation
        controller.request(transaction) { error in
            guard let error else { return }
            continuation.yield(.transactionFailed(kind, callID, String(describing: error)))
        }
    }

    private func handle(for call: CallSnapshot) -> CXHandle {
        CXHandle(type: .generic, value: call.systemName)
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

/// What the calls ask of the system's call screen and hear back from it: CallKit on a device, a fake
/// in the tests, where the simulator's own CallKit keeps calls across tests.
protocol CallKitReporting: AnyObject, Sendable {
    var events: AsyncStream<CallKitController.Event> { get }
    func requestStart(_ call: CallSnapshot)
    func requestAnswer(_ call: CallSnapshot)
    func requestEnd(_ call: CallSnapshot)
    func requestEnd(callID: UUID)
    func requestMute(_ call: CallSnapshot, muted: Bool)
    func reportIncoming(callID: UUID, name: String, video: Bool) async throws
    func updateIncoming(_ call: CallSnapshot, hasVideo: Bool)
    func reportVideo(_ call: CallSnapshot, hasVideo: Bool)
    func reportConnected(_ call: CallSnapshot)
    func reportEnded(_ call: CallSnapshot, reason: CXCallEndedReason)
    func reportEnded(callID: UUID, reason: CXCallEndedReason)
    func complete(_ actionID: UUID, success: Bool)
}

extension CallKitReporting {
    func reportIncoming(_ call: CallSnapshot, video: Bool) async throws {
        try await reportIncoming(callID: call.callKitID, name: call.systemName, video: video)
    }
}
