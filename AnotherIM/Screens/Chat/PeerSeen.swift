import SwiftUI

/// The line under a contact's name in the chat header, anotherim-js's
/// (`state/idle.ts` seenShow / seenText, `state/peer-presence.ts`, the user,
/// 2026-10-10: "Replace the 'Inactive' in status bar with statuses with
/// same logic as anotherim-js"): their status text first, else what their
/// last interaction (XEP-0319) says -- "Online" under five minutes or while
/// they type or are in the chat (XEP-0085), "Last seen 3 hours ago" under a
/// day, "Last seen 3 Oct, 14:20" after -- else their show in words.
enum PeerSeen {
    /// Idle for less than this is active.
    static let activeSeconds: TimeInterval = 5 * 60
    /// Idle for this long or more is extended away.
    static let awaySeconds: TimeInterval = 24 * 3600

    /// The colour the line takes (anotherim-js `presenceTone`).
    enum Tone: Equatable, Sendable {
        /// Online, by an idle time or a chat state.
        case good
        /// Online by its presence only, not confirmed: "Last seen recently".
        case recent
        /// Away.
        case busy
        /// Extended away or do not disturb.
        case bad
        /// Offline, or nothing known.
        case off
    }

    /// One resource of the contact, as `presence resources` gives it.
    struct Resource: Equatable, Sendable {
        let resource: String
        let show: String
        let status: String
        /// XEP-0319: idle since, microseconds; 0 for not idle.
        let idleSince: Int64
    }

    /// A wire show as one of the five, `offline` for anything else
    /// (anotherim-js `asShow`); tacky's `available` stands for none.
    static func show(_ wire: String) -> String {
        switch wire {
        case "available", "chat", "away", "xa", "dnd": wire
        default: "offline"
        }
    }

    /// How long ago an idle stamp (µs) is, or nil when there is none worth trusting.
    static func idleFor(_ idleSince: Int64, now: Date) -> TimeInterval? {
        guard idleSince > 0 else { return nil }
        // A stamp in the future is now; a minute of skew either way is ours.
        return max(0, now.timeIntervalSince1970 - TimeInterval(idleSince) / 1_000_000)
    }

    /// The show to colour the contact by: online while engaged or idle
    /// under `activeSeconds`, whatever the presence says; away until
    /// `awaySeconds`, extended away after; dnd and offline stay; with no
    /// idle time an online presence is only "recent".
    static func seenShow(_ show: String, idleSince: Int64, now: Date, engaged: Bool) -> String {
        guard ["available", "chat", "away", "xa"].contains(show) else { return show }
        if engaged { return show == "chat" ? show : "available" }
        guard let idle = idleFor(idleSince, now: now) else {
            return show == "available" || show == "chat" ? "recent" : show
        }
        if idle < activeSeconds { return show == "chat" ? show : "available" }
        return idle < awaySeconds ? "away" : "xa"
    }

    /// The words: the status text, else the idle time's, else the show's.
    static func seenText(_ show: String, status: String, idleSince: Int64, now: Date, engaged: Bool) -> String {
        if !status.isEmpty { return status }
        let seen = seenShow(show, idleSince: idleSince, now: now, engaged: engaged)
        if seen == "recent" {
            return String(localized: "Chat.seen.recently", defaultValue: "Last seen recently")
        }
        guard let idle = idleFor(idleSince, now: now), seen == "away" || seen == "xa" else {
            return showText(seen)
        }
        return seen == "xa" ? lastSeen(on: now.addingTimeInterval(-idle)) : lastSeen(ago: idle)
    }

    static func tone(_ seen: String) -> Tone {
        switch seen {
        case "recent": .recent
        case "available", "chat": .good
        case "away": .busy
        case "xa", "dnd": .bad
        default: .off
        }
    }

    /// A show in words (anotherim-js `showText`).
    static func showText(_ show: String) -> String {
        switch show {
        case "available": String(localized: "Chat.seen.online", defaultValue: "Online")
        case "chat": String(localized: "Chat.seen.chat", defaultValue: "Free to chat")
        case "away": String(localized: "Chat.seen.away", defaultValue: "Away")
        case "xa": String(localized: "Chat.seen.xa", defaultValue: "Extended away")
        case "dnd": String(localized: "Chat.seen.dnd", defaultValue: "Do not disturb")
        default: String(localized: "Chat.seen.offline", defaultValue: "Offline")
        }
    }

    /// "Last seen 3 minutes ago" under the hour, "Last seen 3 hours ago" after.
    static func lastSeen(ago seconds: TimeInterval) -> String {
        let minutes = max(1, Int(seconds / 60))
        if minutes < 60 {
            return minutes == 1
                ? String(localized: "Chat.seen.minuteAgo", defaultValue: "Last seen 1 minute ago")
                : String(localized: "Chat.seen.minutesAgo", defaultValue: "Last seen \(minutes) minutes ago")
        }
        let hours = minutes / 60
        return hours == 1
            ? String(localized: "Chat.seen.hourAgo", defaultValue: "Last seen 1 hour ago")
            : String(localized: "Chat.seen.hoursAgo", defaultValue: "Last seen \(hours) hours ago")
    }

    /// "Last seen 3 Oct, 14:20".
    static func lastSeen(on date: Date) -> String {
        let when = date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return String(localized: "Chat.seen.on", defaultValue: "Last seen \(when)")
    }

    /// The device used last first, as the header reads its status
    /// (anotherim-js `byLastInteraction`): online before offline, an idle
    /// time before none, the newer before the older, then the more present
    /// show, then the name.
    static func byLastInteraction(_ lhs: Resource, _ rhs: Resource) -> Bool {
        let lhsOff = lhs.show == "offline", rhsOff = rhs.show == "offline"
        if lhsOff != rhsOff { return !lhsOff }
        let lhsIdle = lhs.idleSince > 0, rhsIdle = rhs.idleSince > 0
        if lhsIdle != rhsIdle { return !lhsIdle }
        if lhs.idleSince != rhs.idleSince { return lhs.idleSince > rhs.idleSince }
        if rank(lhs.show) != rank(rhs.show) { return rank(lhs.show) < rank(rhs.show) }
        return lhs.resource < rhs.resource
    }

    private static func rank(_ show: String) -> Int {
        ["chat", "available", "away", "xa", "dnd", "offline"].firstIndex(of: show) ?? 6
    }
}

extension PeerSeen.Tone {
    /// anotherim-js's `--positive`, `--warning` and `--negative` (theme.css),
    /// and `--presence-recent` halfway between the first two.
    var color: Color {
        switch self {
        case .good: Color(red: 0x2E / 255, green: 0x9D / 255, blue: 0x5B / 255)
        case .recent: Color(red: 0x84 / 255, green: 0x95 / 255, blue: 0x2E / 255)
        case .busy: Color(red: 0xD9 / 255, green: 0x8C / 255, blue: 0x00 / 255)
        case .bad: Color(red: 0xD9 / 255, green: 0x30 / 255, blue: 0x25 / 255)
        case .off: SharedStyle.Colors.Text.sub
        }
    }
}
