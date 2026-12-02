import Foundation

/// Where reading an open chat stands this visit (web's `chat-view.ts #newMark` and the read hold of
/// `history.ts`): the read point it opened with, the new messages line, and what marking read waits
/// for -- the list to land on the line, or the window drawn under a catch-up to be read again. The
/// view model pages and marks; this keeps the flags those steps turn, and which of them may go on.
struct ChatReading {
    /// What the opening's read point comes to, once it and the newest page are in.
    enum Placement: Equatable {
        /// The page stops short of the read point: the page around it is read, once (`sought`).
        case seek(Int64)
        /// The line goes over this row; reading counts once the list has landed on it.
        case line(Int64)
        /// No line this visit: reading counts now.
        case release
    }

    /// The row the new messages line stands over, for this visit.
    private(set) var firstUnread: Int64?
    /// The read point asked at the opening, until the line is placed.
    private(set) var readPoint: Int64?
    /// The read point this visit opened with, kept once the line is placed: a catch-up that covered
    /// the opening may bring unread rows from under the line (`refilled`).
    private(set) var visitReadPoint: Int64?
    private(set) var soughtReadPoint = false
    /// a jump the reader asked for this visit: the read point coming after it moves nobody
    private(set) var jumped = false
    /// Marking read waits: the opening has not placed the line and landed on it yet.
    private(set) var isHeld = false
    /// Reading waits for the catch-up the opening was drawn under: marking the newest row read would
    /// read the rows its holes still hide.
    private(set) var isHeldForCatchup = false
    /// A window-drawing page (`init`, a jump's) was asked or answered while a catch-up covered the
    /// chat: libtacky drew it over the holes the run had yet to fill, so it is read again at the
    /// run's `<CatchupDone>` (HANDBOOK, `message history`).
    private(set) var drawnUnderCatchup = false
    /// That read (`fresh`) is out: the line is placed again when it lands.
    private(set) var refilling = false

    /// The read point is being asked: nothing is read until it is placed.
    mutating func asking() {
        isHeld = true
    }

    /// Rows are unread past `timestamp`.
    mutating func pointKnown(_ timestamp: Int64) {
        readPoint = timestamp
        visitReadPoint = timestamp
    }

    /// The read point and the window, met: `nil` while there is nothing to place (no point asked,
    /// or the line placed already). `oldest` is the window's oldest row, `firstUnread` finds the
    /// first unread row of the window past a point.
    mutating func place(oldest: Int64?, olderExhausted: Bool, firstUnread find: (Int64) -> Int64?) -> Placement? {
        guard let point = readPoint, firstUnread == nil else { return nil }
        if jumped {
            readPoint = nil
            return .release
        }
        let reaches = oldest.map { $0 <= point } ?? true
        if !reaches, !olderExhausted, !soughtReadPoint {
            return .seek(point)
        }
        readPoint = nil
        guard let first = find(point) else { return .release }
        firstUnread = first
        return .line(first)
    }

    /// The page around the read point is asked. After the jump that asks it: the jump cancels
    /// what was out, and a cancelled seek takes the line with it (`cancelled`).
    mutating func sought() {
        soughtReadPoint = true
    }

    /// The landing is over: true when reading counts now, false when it waits for the window drawn
    /// under a catch-up still running to be read again (`refillEnded`).
    mutating func release(catchupBusy: Bool) -> Bool {
        if (catchupBusy && drawnUnderCatchup) || refilling {
            isHeldForCatchup = true
            return false
        }
        isHeld = false
        return true
    }

    /// Reading held for a catch-up is let go; true when it was held.
    mutating func takeCatchupHold() -> Bool {
        guard isHeldForCatchup else { return false }
        isHeldForCatchup = false
        return true
    }

    /// The line goes with the visit: the chat read and left, or answered. True when a line was shown.
    mutating func dropLine() -> Bool {
        visitReadPoint = nil
        guard firstUnread != nil else { return false }
        firstUnread = nil
        return true
    }

    /// A jump the reader asked for: the visit's line takes them nowhere now.
    mutating func jump() {
        visitReadPoint = nil
        jumped = true
    }

    /// The newest rows asked for again: the visit's line takes the reader nowhere now, and reading
    /// waits for no catch-up's read again.
    mutating func backToNewest() {
        visitReadPoint = nil
        if isHeldForCatchup {
            isHeldForCatchup = false
            isHeld = false
        }
    }

    /// The page around the read point was cancelled with the rest: no line this visit.
    mutating func cancelled() {
        guard soughtReadPoint, readPoint != nil else { return }
        readPoint = nil
        visitReadPoint = nil
        isHeld = false
    }

    mutating func drawnUnder() {
        drawnUnderCatchup = true
    }

    mutating func drawnRead() {
        drawnUnderCatchup = false
    }

    mutating func refillStarted() {
        refilling = true
    }

    mutating func refillEnded() {
        refilling = false
    }

    /// A refill brought unread rows from under the line: it goes over the first of them.
    mutating func moveLine(to first: Int64) {
        firstUnread = first
    }
}
