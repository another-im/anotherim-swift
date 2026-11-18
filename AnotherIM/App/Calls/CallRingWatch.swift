import Foundation

/// How long an incoming call may ring on CallKit, by the sid it rings
/// under: the bound on a ring nobody is left to stop.
///
/// The backend stops a ring it knows of: a sibling device's `<reject/>` or
/// `<proceed/>` carbon, the caller's `<retract/>`, its own ring timer
/// (calls.tcl `RingMs`, the `offer_timeout` setting), and since libtacky
/// 1.2.21 the same read from the archive at connect, each told as
/// `calls Ended`. A ring the VoIP push started before the backend was up
/// is stopped by mod_apush's call-end push (`CallsModel.endRingFromPush`);
/// should that be lost too, nothing is left to stop it, and the push says
/// nothing of when it was sent. So:
///
/// - a push no `calls Incoming` confirmed within `confirmTimeout` is over;
/// - a ring nobody answered is over `ringTimeout` after it was reported,
///   confirmed or not, should the backend's own timer not have said so:
///   the ring's length (`ringCap`, libtacky's `offer_timeout`, the one the
///   backend and the caller ring by) and a margin for the caller's word;
/// - a sid that was over is remembered for `endedMemory`, and a push for it
///   again (the server pushing the same propose on) never rings;
/// - a sid another device took or the caller gave up, as a call-end push
///   said (`endedElsewhere`), is not rung by the backend's late
///   `calls Incoming` for it either.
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

    /// libtacky's ring when `offer_timeout` is unset (setting.tcl
    /// `tacky_offer_timeout_ms`), and the bounds it takes a value within.
    static let defaultRingCap: Duration = .seconds(60)
    static let ringCapRange: ClosedRange<Int> = 10 ... 600
    /// Long enough for the store to open, the session to come up and the
    /// propose to arrive; well short of the caller's ring.
    static let confirmTimeout: Duration = .seconds(30)
    /// Past the ring's length, for the caller's `<retract/>` to come.
    static let ringMargin: Duration = .seconds(10)
    static let endedMemory: Duration = .seconds(600)

    /// How long a call rings: libtacky's `offer_timeout`, read by the model
    /// (`ringCap(setting:)`).
    var ringCap: Duration = Self.defaultRingCap

    /// The ring's length and a margin for the caller's `<retract/>`.
    var ringTimeout: Duration {
        ringCap + Self.ringMargin
    }

    private(set) var rings: [String: Ring] = [:]
    private var ended: [String: Instant] = [:]
    private var endedElsewhere: [String: Instant] = [:]

    /// `setting get offer_timeout`'s answer as the ring's length, as
    /// libtacky reads it: whole seconds within `ringCapRange`, anything
    /// else (unset, out of range) the default.
    static func ringCap(setting: String?) -> Duration {
        guard let raw = setting?.trimmingCharacters(in: .whitespaces), let seconds = Int(raw),
              ringCapRange.contains(seconds)
        else { return defaultRingCap }
        return .seconds(seconds)
    }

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

    /// The call is over for this device by a call-end push: answered or
    /// declined on another device, or given up by the caller. The backend
    /// may not know yet, and its `calls Incoming` for it must not ring.
    mutating func endedElsewhere(_ sid: String, at now: Instant) {
        ended(sid, at: now)
        endedElsewhere[sid] = now
        endedElsewhere = endedElsewhere.filter { now - $0.value < Self.endedMemory }
    }

    /// Whether `sid` ended within `endedMemory`: a push for it is stale.
    func isOver(_ sid: String, at now: Instant) -> Bool {
        guard let at = ended[sid] else { return false }
        return now - at < Self.endedMemory
    }

    /// Whether a call-end push said `sid` was over, within `endedMemory`.
    func isEndedElsewhere(_ sid: String, at now: Instant) -> Bool {
        guard let at = endedElsewhere[sid] else { return false }
        return now - at < Self.endedMemory
    }

    func deadline(of sid: String) -> Instant? {
        guard let ring = rings[sid] else { return nil }
        let rangOut = ring.reportedAt + ringTimeout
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
            let expiry: Expiry = ring.confirmed || now - ring.reportedAt >= ringTimeout ? .rangOut : .unconfirmed
            return (sid, expiry)
        }
        for item in due {
            ended(item.sid, at: now)
        }
        return due.sorted { $0.sid < $1.sid }
    }
}
