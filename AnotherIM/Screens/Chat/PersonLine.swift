import Foundation

/// The line under a person's name in the chat header (anotherim-js
/// state/idle.ts `personLine`, the status-line policy of 2026-10-27), one
/// of three:
///
/// - `status`: their one status (libtacky's `status` module: their
///   XEP-0107 mood, else the presence <status/> of the device they used
///   last), emoji and text as one line;
/// - `seen`: no status, but a last seen to say -- "Last seen recently" (an
///   online presence with no idle time), "Last seen 3 hours ago" under a
///   day, "Last seen 3 Oct, 14:20" after, or a gateway's (`gatewaySeen`);
/// - `state`: neither, the state alone (`stateWord`): Online, Busy, Not
///   available.
///
/// `tone` is `seenShow`'s reading, the show the line is coloured by.
struct PersonLine: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        case status
        case seen
        case state
    }

    let kind: Kind
    let text: String
    /// `available`, `chat`, `recent`, `away`, `xa`, `dnd`, or `offline`.
    let tone: String

    /// What a gateway's contact says when not online (last-activity.ts
    /// `gatewaySeen`): the words, and the show they come with.
    struct Gateway: Equatable, Sendable {
        let text: String
        /// `available`, `away`, `xa` or `offline`.
        let show: String
    }

    /// Idle for less than this is active (idle.ts `ACTIVE_MS`).
    static let activeInterval: TimeInterval = 5 * 60
    /// Idle for this long or more is extended away (idle.ts `AWAY_MS`).
    static let awayInterval: TimeInterval = 24 * 3600

    /// The line for `show` (a chat row's or `presence get`'s: `available`,
    /// `chat`, `away`, `xa`, `dnd`; `""` or `offline` for offline), their one
    /// status, and their XEP-0319 idle time in microseconds (0 for none).
    /// `engaged` is typing or in the chat (XEP-0085 `active` within
    /// `activeInterval`), which counts as online.
    static func make(
        show: String,
        status: String,
        idleSince: Int64,
        now: Date = Date(),
        engaged: Bool = false,
        gateway: Gateway? = nil
    ) -> PersonLine {
        if let gateway, !gateway.text.isEmpty {
            // gatewaySeen gives its words only for a status that is no
            // status of their own: Telegram's online, or its last seen.
            let online = gateway.show == "available"
            return PersonLine(kind: online ? .state : .seen, text: online ? stateWord("available") : gateway.text, tone: gateway.show)
        }
        let seen = seenShow(show, idleSince: idleSince, now: now, engaged: engaged)
        let words = status.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty {
            return PersonLine(kind: .status, text: words, tone: seen)
        }
        let idle = idleFor(idleSince, now: now)
        if seen == "recent" {
            return PersonLine(kind: .seen, text: lastSeenRecently, tone: seen)
        }
        if let idle, seen == "away" || seen == "xa" {
            let text = seen == "xa" ? lastSeen(date: now.addingTimeInterval(-idle)) : seenAgo(idle)
            return PersonLine(kind: .seen, text: text, tone: seen)
        }
        return PersonLine(kind: .state, text: stateWord(seen), tone: seen)
    }

    /// How long ago an idle stamp (µs) is, or nil when there is none worth
    /// trusting; a stamp in the future is now (idle.ts `idleFor`).
    static func idleFor(_ idleSince: Int64, now: Date) -> TimeInterval? {
        guard idleSince > 0 else { return nil }
        return max(0, now.timeIntervalSince1970 - TimeInterval(idleSince) / 1_000_000)
    }

    /// The show to colour a contact by (idle.ts `seenShow`): online while
    /// `engaged` or while the last interaction is under `activeInterval`
    /// old, away from then until `awayInterval`, extended away after. Do not
    /// disturb and offline stay what they are; an online presence with no
    /// idle time is not known for sure, `recent`.
    static func seenShow(_ show: String, idleSince: Int64, now: Date, engaged: Bool = false) -> String {
        let known = ["available", "chat", "away", "xa"]
        guard known.contains(show) else { return show.isEmpty ? "offline" : show }
        if engaged { return show == "chat" ? show : "available" }
        guard let idle = idleFor(idleSince, now: now) else {
            return show == "available" || show == "chat" ? "recent" : show
        }
        if idle < activeInterval { return show == "chat" ? show : "available" }
        return idle < awayInterval ? "away" : "xa"
    }

    /// The state alone (idle.ts `stateWord`): "Online" for available, free
    /// to chat and recent, "Busy" for do not disturb, "Not available" for
    /// the rest.
    static func stateWord(_ show: String) -> String {
        switch show {
        case "available", "chat", "recent":
            return String(localized: "Presence.state.online", defaultValue: "Online")

        case "dnd":
            return String(localized: "Presence.state.busy", defaultValue: "Busy")

        default:
            return String(localized: "Presence.state.notAvailable", defaultValue: "Not available")
        }
    }

    static var lastSeenRecently: String {
        String(localized: "Presence.seen.recently", defaultValue: "Last seen recently")
    }

    /// Under a day (views/format.ts `seenAgo`): "Last seen 10 minutes ago",
    /// "Last seen 3 hours ago"; a minute at least.
    static func seenAgo(_ interval: TimeInterval) -> String {
        let minutes = max(1, Int(interval / 60))
        if minutes < 60 {
            return String(localized: "Presence.seen.minutes", defaultValue: "Last seen \(minutes) minutes ago")
        }
        let hours = minutes / 60
        return String(localized: "Presence.seen.hours", defaultValue: "Last seen \(hours) hours ago")
    }

    /// Past a day: "Last seen 3 Oct, 14:20" in the reader's own words and
    /// time zone (views/format.ts `sinceDate`).
    static func lastSeen(date: Date) -> String {
        let when = date.formatted(.dateTime.day().month(.abbreviated).hour().minute())
        return String(localized: "Presence.seen.date", defaultValue: "Last seen \(when)")
    }
}

// MARK: - Gateways (#58)

extension PersonLine {
    /// A gateway's contact's line (last-activity.ts `gatewaySeen`): online by
    /// the gateway's word, which Telegram knows for sure, or when they were
    /// last online -- from XEP-0319's idle time, from an older gateway's
    /// "Last seen 2026-10-26 22:41 UTC", or from XEP-0012 (`lastActivity`,
    /// asked now and then) -- in our words and zone, or Telegram's coarse
    /// "within a week" in ours. A status of their own (not "Last seen ...")
    /// is left alone, and so is anyone not behind a gateway: nil then.
    /// `behindGateway` is the contact's domain being a gateway, `isGateway`
    /// the JID being the gateway itself.
    static func gatewaySeen(
        show: String,
        status: String,
        idleSince: Int64,
        behindGateway: Bool,
        isGateway: Bool = false,
        lastActivity: Date? = nil,
        now: Date = Date()
    ) -> Gateway? {
        let words = status.trimmingCharacters(in: .whitespacesAndNewlines)
        if show == "available" || show == "chat" {
            guard words.isEmpty, idleSince <= 0, behindGateway || isGateway else { return nil }
            return Gateway(text: stateWord("available"), show: "available")
        }
        guard ["away", "xa", "offline", ""].contains(show) else { return nil }
        if !words.isEmpty, !words.lowercased().hasPrefix("last seen") { return nil }
        guard behindGateway else { return nil }
        let coarse = coarseSeen(words)
        var seen: Date?
        if idleSince > 0 {
            seen = Date(timeIntervalSince1970: TimeInterval(idleSince) / 1_000_000)
        } else {
            seen = utcSeen(words)
        }
        // Telegram gives no time with a coarse status; XEP-0012 is asked only without one.
        if seen == nil, coarse.isEmpty { seen = lastActivity }
        var text = ""
        if let seen {
            let ago = max(0, now.timeIntervalSince(seen))
            text = ago < awayInterval ? seenAgo(ago) : lastSeen(date: seen)
        } else {
            // Words with no time we could read stay the gateway's; an away
            // with no words at all is Telegram's "recently".
            text = !coarse.isEmpty ? coarse : !words.isEmpty ? words : (show == "away" || show == "xa" ? lastSeenRecently : "")
        }
        guard !text.isEmpty else { return nil }
        return Gateway(text: text, show: show == "away" || show == "xa" ? show : "offline")
    }

    /// Telegram's coarse last-seen statuses, as tackygram words them, in ours.
    static func coarseSeen(_ words: String) -> String {
        var key = words.lowercased()
        if key.hasSuffix(".") { key.removeLast() }
        switch key {
        case "last seen recently":
            return lastSeenRecently

        case "last seen within a week":
            return String(localized: "Presence.seen.week", defaultValue: "Last seen within a week")

        case "last seen within a month":
            return String(localized: "Presence.seen.month", defaultValue: "Last seen within a month")

        case "last seen a long time ago":
            return String(localized: "Presence.seen.longAgo", defaultValue: "Last seen a long time ago")

        default:
            return ""
        }
    }

    /// The time in an older tackygram's "Last seen 2026-10-26 22:41 UTC".
    static func utcSeen(_ words: String) -> Date? {
        let pattern = #"^last seen (\d{4})-(\d{2})-(\d{2})[ T](\d{2}):(\d{2})(?::(\d{2}))? ?UTC$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: words, range: NSRange(words.startIndex..., in: words))
        else { return nil }
        let number = { (index: Int) -> Int? in
            Range(match.range(at: index), in: words).flatMap { Int(words[$0]) }
        }
        var parts = DateComponents()
        parts.year = number(1)
        parts.month = number(2)
        parts.day = number(3)
        parts.hour = number(4)
        parts.minute = number(5)
        parts.second = number(6) ?? 0
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar.date(from: parts)
    }
}
