import Foundation

/// The rings a VoIP push reported to CallKit before the backend saw the call, by sid, matched to the
/// `calls Incoming` that follows; and what an answer or an end from the system's screen means for one
/// meanwhile. The model tells CallKit and the backend; this keeps what each ring stands at.
@MainActor
struct PushedRings {
    struct Ring {
        enum Action: Equatable {
            case answer
            case end
        }

        let callKitID: UUID
        let peer: BareJID
        let isVideo: Bool
        /// The push named the caller from the server's roster: a contact.
        var isVouched = false
        var action: Action?
        var answerActionID: UUID?
        /// The bound on an answered ring waiting for its propose.
        var timeout: Task<Void, Never>?

        var isEnded: Bool {
            action == .end
        }
    }

    /// What an answer from the system's screen comes to.
    struct Answer {
        let sid: String
        /// An earlier answer action of the same ring, to be failed.
        let superseded: UUID?
        /// The first answer: the store opens and the wait for the propose starts.
        let isFirst: Bool
    }

    /// What an end from the system's screen comes to.
    struct End {
        /// The answer the ring was waiting on, to be failed.
        let pendingAnswer: UUID?
    }

    private var rings: [String: Ring] = [:]

    func contains(_ sid: String) -> Bool {
        rings[sid] != nil
    }

    /// A ring CallKit still shows: not ended from the system's screen.
    var isRinging: Bool {
        rings.values.contains { !$0.isEnded }
    }

    func sid(of callKitID: UUID) -> String? {
        rings.first { $0.value.callKitID == callKitID }?.key
    }

    mutating func add(_ ring: Ring, sid: String) {
        rings[sid] = ring
    }

    mutating func remove(_ sid: String) {
        rings[sid]?.timeout?.cancel()
        rings[sid] = nil
    }

    /// The ring taken out, its wait cancelled: the propose came, or the ring is over.
    mutating func take(_ sid: String) -> Ring? {
        guard var ring = rings.removeValue(forKey: sid) else { return nil }
        ring.timeout?.cancel()
        ring.timeout = nil
        return ring
    }

    /// Every ring taken out, their waits cancelled.
    mutating func takeAll() -> [Ring] {
        let all = rings.keys.compactMap { take($0) }
        rings.removeAll()
        return all
    }

    mutating func setTimeout(_ task: Task<Void, Never>, for sid: String) {
        rings[sid]?.timeout?.cancel()
        rings[sid]?.timeout = task
    }

    /// The system's screen answered a ring; nil when no ring has that call.
    mutating func answer(callKitID: UUID, actionID: UUID) -> Answer? {
        guard let sid = sid(of: callKitID), var ring = rings[sid] else { return nil }
        let superseded = ring.answerActionID.flatMap { $0 == actionID ? nil : $0 }
        let isFirst = ring.action != .answer
        ring.action = .answer
        ring.answerActionID = actionID
        rings[sid] = ring
        return Answer(sid: sid, superseded: superseded, isFirst: isFirst)
    }

    /// The system's screen ended a ring; nil when no ring has that call.
    mutating func end(callKitID: UUID) -> End? {
        guard let sid = sid(of: callKitID), var ring = rings[sid] else { return nil }
        let answer = ring.answerActionID
        ring.answerActionID = nil
        ring.action = .end
        rings[sid] = ring
        return End(pendingAnswer: answer)
    }
}
