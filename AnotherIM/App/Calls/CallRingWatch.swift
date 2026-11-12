import Foundation

/// How long an incoming call may ring on CallKit, by the sid it rings
/// under: the bound on a ring nobody is left to stop.
///
/// The backend stops a ring it knows of: a sibling device's `<reject/>` or
/// `<proceed/>` carbon, the caller's `<retract/>`, its own 60 s ring timer
/// (calls.tcl `RING_TIMEOUT_MS`), each told as `calls Ended`. A ring only
/// the VoIP push started has nobody to stop it: the backend saw no propose
/// (a fresh session is not given one another device of ours was online
/// for, and the carbon of that device's answer went out before our session
/// was up), and the push says nothing of when it was sent. So:
///
/// - a push no `calls Incoming` confirmed within `confirmTimeout` is over;
/// - a ring nobody answered is over `ringTimeout` after it was reported,
///   confirmed or not, should the backend's own timer not have said so;
/// - a sid that was over is remembered for `endedMemory`, and a push for it
///   again (the server pushing the same propose on) never rings.
///
/// The instants are the caller's (`ContinuousClock` in the app, a fixed one
/// in the tests), so the watch keeps no clock and no timer of its own.
struct CallRingWatch {
    typealias Instant = ContinuousClock.Instant

    enum Expiry: Equatable {
        /// No `calls Incoming` came for the pushed sid.
        case unconfirmed
        /// It rang the whole of `ringTimeout` and nobody answered.
        case rangOut
    }

    struct Ring: Equatable {
        let reportedAt: Instant
        var confirmed: Bool
    }

    /// Long enough for the store to open, the session to come up and the
    /// propose to arrive; well short of the caller's 60 s ring.
    static let confirmTimeout: Duration = .seconds(30)
    /// The caller's ring (60 s) and a margin for its `<retract/>` to come.
    static let ringTimeout: Duration = .seconds(70)
    static let endedMemory: Duration = .seconds(600)

    private(set) var rings: [String: Ring] = [:]
    private var ended: [String: Instant] = [:]

    /// A ring CallKit was told of: unconfirmed for a push, confirmed for a
    /// call the backend reported itself. A sid already ringing keeps when it
    /// started.
    mutating func ring(_ sid: String, at now: Instant, confirmed: Bool) {
        if var ring = rings[sid] {
            ring.confirmed = ring.confirmed || confirmed
            rings[sid] = ring
            return
        }
        rings[sid] = Ring(reportedAt: now, confirmed: confirmed)
    }

    /// The backend's `calls Incoming` for a sid a push rang.
    mutating func confirm(_ sid: String) {
        rings[sid]?.confirmed = true
    }

    /// Answered: the ring is over, the call is not.
    mutating func answered(_ sid: String) {
        rings.removeValue(forKey: sid)
    }

    /// The call is over, however it ended.
    mutating func ended(_ sid: String, at now: Instant) {
        rings.removeValue(forKey: sid)
        ended[sid] = now
        ended = ended.filter { now - $0.value < Self.endedMemory }
    }

    /// Whether `sid` ended within `endedMemory`: a push for it is stale.
    func isOver(_ sid: String, at now: Instant) -> Bool {
        guard let at = ended[sid] else { return false }
        return now - at < Self.endedMemory
    }

    func deadline(of sid: String) -> Instant? {
        guard let ring = rings[sid] else { return nil }
        let rangOut = ring.reportedAt + Self.ringTimeout
        return ring.confirmed ? rangOut : min(ring.reportedAt + Self.confirmTimeout, rangOut)
    }

    /// When the next ring is due to be given up, nil with none ringing.
    var nextDeadline: Instant? {
        rings.keys.compactMap { deadline(of: $0) }.min()
    }

    /// The rings due by `now`, taken off the watch and remembered as over.
    mutating func expire(at now: Instant) -> [(sid: String, expiry: Expiry)] {
        let due = rings.compactMap { sid, ring -> (sid: String, expiry: Expiry)? in
            guard let deadline = deadline(of: sid), deadline <= now else { return nil }
            let expiry: Expiry = ring.confirmed || now - ring.reportedAt >= Self.ringTimeout ? .rangOut : .unconfirmed
            return (sid, expiry)
        }
        for item in due {
            ended(item.sid, at: now)
        }
        return due.sorted { $0.sid < $1.sid }
    }
}
