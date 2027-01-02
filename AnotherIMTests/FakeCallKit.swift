import CallKit
import Foundation
@testable import AnotherIM

/// The system's call screen for the tests: it takes every report, answers each request as CallKit
/// would with an action event, and says what it was told.
final class FakeCallKit: CallKitReporting, @unchecked Sendable {
    enum Report: Equatable {
        case incoming(UUID)
        case updated(UUID)
        case connected(UUID)
        case ended(UUID, CXCallEndedReason)
        case completed(UUID, Bool)
        case video(UUID, Bool)
    }

    let events: AsyncStream<CallKitController.Event>
    private let continuation: AsyncStream<CallKitController.Event>.Continuation
    private let lock = NSLock()
    private var told: [Report] = []
    private var ringVideo: [UUID: Bool] = [:]
    private var names: [UUID: String] = [:]
    /// Set to have the next incoming report refused.
    var refusesReports = false
    /// Run inside an incoming report, before it returns: what lands while CallKit is being told.
    var whileReporting: (@Sendable () async -> Void)?

    init() {
        (events, continuation) = AsyncStream.makeStream()
    }

    var reports: [Report] { lock.withLock { told } }

    /// whether a ring said it was a video call
    func ringsWithVideo(_ callID: UUID) -> Bool? {
        lock.withLock { ringVideo[callID] }
    }

    /// the name a call was last told under
    func name(of callID: UUID) -> String? {
        lock.withLock { names[callID] }
    }

    /// The calls reported and not ended.
    var ringing: [UUID] {
        var calls: [UUID] = []
        for report in reports {
            switch report {
            case .incoming(let id): calls.append(id)
            case .ended(let id, _): calls.removeAll { $0 == id }
            default: break
            }
        }
        return calls
    }

    /// An event as the system's screen would send it.
    func deliver(_ event: CallKitController.Event) {
        continuation.yield(event)
    }

    private func note(_ report: Report) {
        lock.withLock { told.append(report) }
    }

    func requestStart(_ call: CallSnapshot) {
        deliver(.action(.start, call.callKitID, UUID()))
    }

    func requestAnswer(_ call: CallSnapshot) {
        deliver(.action(.answer, call.callKitID, UUID()))
    }

    func requestEnd(_ call: CallSnapshot) {
        requestEnd(callID: call.callKitID)
    }

    func requestEnd(callID: UUID) {
        deliver(.action(.end, callID, UUID()))
    }

    func requestMute(_ call: CallSnapshot, muted: Bool) {
        deliver(.mute(call.callKitID, UUID(), muted))
    }

    func reportIncoming(callID: UUID, name: String, video: Bool) async throws {
        if refusesReports { throw CXErrorCodeIncomingCallError(.unknown) }
        lock.withLock {
            ringVideo[callID] = video
            names[callID] = name
        }
        note(.incoming(callID))
        await whileReporting?()
    }

    func updateIncoming(_ call: CallSnapshot, hasVideo _: Bool) {
        lock.withLock { names[call.callKitID] = call.systemName }
        note(.updated(call.callKitID))
    }

    func reportVideo(_ call: CallSnapshot, hasVideo: Bool) {
        note(.video(call.callKitID, hasVideo))
    }

    func reportConnected(_ call: CallSnapshot) {
        note(.connected(call.callKitID))
    }

    func reportEnded(_ call: CallSnapshot, reason: CXCallEndedReason) {
        note(.ended(call.callKitID, reason))
    }

    func reportEnded(callID: UUID, reason: CXCallEndedReason) {
        note(.ended(callID, reason))
    }

    func complete(_ actionID: UUID, success: Bool) {
        note(.completed(actionID, success))
    }
}
