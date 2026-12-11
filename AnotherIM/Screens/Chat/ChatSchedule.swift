import Foundation

/// One chat's scheduled messages and whether the chat can be scheduled at
/// all (anotherim-js `state/schedule.ts`, per chat rather than per store).
///
/// The list is read when the chat opens and again on every `schedule
/// <Changed>` naming it -- here or on another device, or the scheduler's
/// own doing -- one read at a time, a change during one read once more
/// after it. Whether the chat can be scheduled (`schedule supported`) is
/// asked once per connection: an answer of `offline` is not kept, and a
/// reconnect asks again, since the scheduler may have become known. Its
/// `max_at` is kept as the horizon it means (`max_at` less the time asked),
/// so a sheet opened days later still offers all of it.
///
/// A change made here (send now, cancel, a new time, new words) is drawn
/// at once as it will be, then the list is read again: a refusal is said
/// in `lastError`, and the read puts back what is true.
@MainActor
final class ChatSchedule: ObservableObject {
    /// By their time, soonest first.
    @Published private(set) var messages: [ScheduledMessage] = []
    /// `nil` while not asked yet (or asked while signed out).
    @Published private(set) var support: TackyTypes.ScheduleSupport?
    /// How far ahead the scheduler takes a message, in microseconds from
    /// now; 0 for no limit known (`ScheduleRules.horizon`).
    @Published private(set) var horizon: Int64 = 0
    /// A refusal in words, for the screen to show once.
    @Published var lastError: String?

    let owner: BareJID
    /// The `chat` of every frame: the peer's bare JID, or a room's `room@service?join`.
    let chat: String

    private let api: @MainActor () -> TackyAPI?
    private var eventsTask: Task<Void, Never>?
    /// Counts the stops: a start that a stop overtook while it subscribed
    /// lets its subscription go.
    private var stops = 0
    private var isReading = false
    private var readAgain = false
    private var isAsking = false
    /// Moved by every change that makes a list in flight stale (the list
    /// emptied by `<Changed>` count 0, a change drawn here): such a list
    /// is not applied when it lands.
    private var generation: UInt64 = 0

    init(owner: BareJID, chat: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        self.chat = chat
        self.api = api
    }

    deinit {
        eventsTask?.cancel()
    }

    /// Listen for the chat's `<Changed>` and the account's connection, and
    /// ask both questions for the first time.
    func start(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let owner = owner
        let chat = chat
        let stopped = stops
        let events = await runtime.events { ChatSchedule.wants($0, owner: owner, chat: chat) }
        let task = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        // Stopped, or started again, while subscribing: this start ends here.
        guard stopped == stops, eventsTask == nil else {
            task.cancel()
            return
        }
        eventsTask = task
        await askSupport()
        await read()
    }

    func stop() {
        stops += 1
        eventsTask?.cancel()
        eventsTask = nil
    }

    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, chat: String) -> Bool {
        guard event.account == owner else { return false }
        switch event.kind {
        case .connectionState:
            return true

        case .scheduleChanged(let changed, _):
            return RoomAddress.sameChat(changed, chat)

        default:
            return false
        }
    }

    func handle(_ event: XMPPEvent) async {
        switch event.kind {
        case .scheduleChanged(_, let count):
            // Nothing left: no need to ask.
            if count == 0 {
                generation &+= 1
                messages = []
            } else {
                await read()
            }

        case .connectionState(let state):
            guard case .ready = state else { return }
            // What the schedulers said may have changed while away, and an
            // answer given while signed out was never kept: asked again, the old one kept until it comes.
            await askSupport(again: true)
            await read()

        default:
            break
        }
    }

    /// Ask `schedule supported` unless an answer is held, or `again` for a new one.
    func askSupport(again: Bool = false) async {
        guard support == nil || again, !isAsking, let api = api() else { return }
        isAsking = true
        defer { isAsking = false }
        do {
            let answer = try await api.scheduleSupported(owner.rawValue, chat: chat)
            // An answer for an account signed out is not kept: asked again once online.
            let kept = answer.reason == "offline" ? nil : answer
            if support != kept { support = kept }
            let reach = ScheduleRules.horizon(maxAt: answer.maxAt, askedAt: Date())
            if horizon != reach { horizon = reach }
        } catch {
            // A refusal (a backend that has no scheduler): nothing can be scheduled.
            let refused = TackyTypes.ScheduleSupport(maxAt: 0, reason: "unsupported", supported: false)
            if support != refused { support = refused }
            if horizon != 0 { horizon = 0 }
        }
    }

    /// Read the list; a read asked for during one runs once more after it.
    func read() async {
        guard let api = api() else { return }
        if isReading {
            readAgain = true
            return
        }
        isReading = true
        defer { isReading = false }
        repeat {
            readAgain = false
            let asked = generation
            if let rows = try? await api.scheduleList(owner.rawValue, chat: chat), asked == generation, rows != messages {
                messages = rows
            }
        } while readAgain
    }

    // MARK: - Changes

    /// Send it now: it leaves the list, and reaches the history when its copy comes back.
    func sendNow(_ message: ScheduledMessage) async {
        await change(message, guess: nil) { api, acc, chat in
            try await api.scheduleSendNow(acc, chat: chat, timestamp: message.timestamp)
        }
    }

    /// Delete it: it is never sent.
    func cancel(_ message: ScheduledMessage) async {
        await change(message, guess: nil) { api, acc, chat in
            try await api.scheduleCancel(acc, chat: chat, timestamp: message.timestamp)
        }
    }

    /// A new time for it (microseconds).
    func reschedule(_ message: ScheduledMessage, at: Int64) async {
        await change(message, guess: message.with(scheduledAt: at)) { api, acc, chat in
            try await api.scheduleEdit(acc, chat: chat, timestamp: message.timestamp, at: at)
        }
    }

    /// New words for it.
    func edit(_ message: ScheduledMessage, body: String) async {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body != message.message.body else { return }
        await change(message, guess: message.with(body: body)) { api, acc, chat in
            try await api.scheduleEdit(acc, chat: chat, timestamp: message.timestamp, body: body)
        }
    }

    /// One change: `guess` drawn at once (`nil`: the row goes), then the call,
    /// then the list read again whatever came of it.
    private func change(
        _ message: ScheduledMessage,
        guess: ScheduledMessage?,
        call: (TackyAPI, String, String) async throws -> Void
    ) async {
        guard let api = api() else { return }
        generation &+= 1
        if let guess {
            messages = messages.map { $0.id == message.id ? guess : $0 }.sorted(by: ScheduledMessage.byTime)
        } else {
            messages.removeAll { $0.id == message.id }
        }
        do {
            try await call(api, owner.rawValue, chat)
        } catch {
            lastError = ScheduleRules.refusalText(error)
        }
        await read()
    }
}

extension ScheduledMessage {
    static func byTime(_ lhs: ScheduledMessage, _ rhs: ScheduledMessage) -> Bool {
        (lhs.scheduledAt, lhs.timestamp) < (rhs.scheduledAt, rhs.timestamp)
    }

    /// The row as a change will leave it, until the list is read again.
    func with(scheduledAt: Int64? = nil, body: String? = nil) -> ScheduledMessage {
        var fields = message.raw.objectValue
        if let scheduledAt { fields["scheduled_at"] = .number(Double(scheduledAt)) }
        if let body {
            var content = (fields["content"] ?? .null).objectValue
            content["body"] = .string(body)
            fields["content"] = .object(content)
            fields["body"] = .string(body)
        }
        return ScheduledMessage(.object(fields))
    }
}

/// The words and the arithmetic of scheduling (anotherim-js
/// `state/schedule.ts` and `views/format.ts` `laterLabel`).
enum ScheduleRules {
    /// The sheet's three presets, in microseconds since the epoch.
    struct Presets: Equatable {
        let inOneHour: Int64
        let inEightHours: Int64
        let tomorrowMorning: Int64
    }

    static func microseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
    }

    static func date(_ microseconds: Int64) -> Date {
        Date(timeIntervalSince1970: TimeInterval(microseconds) / 1_000_000)
    }

    /// In an hour, in eight hours, tomorrow at nine in the local time.
    static func presets(now: Date, calendar: Calendar = .current) -> Presets {
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: tomorrow) ?? tomorrow
        return Presets(
            inOneHour: microseconds(now.addingTimeInterval(3600)),
            inEightHours: microseconds(now.addingTimeInterval(8 * 3600)),
            tomorrowMorning: microseconds(morning)
        )
    }

    /// The scheduler's `max_at` (microseconds, 0 for none) as a span from
    /// the time it was asked: an absolute `max_at` kept for a connection's
    /// life would shrink by every day the connection lasts.
    static func horizon(maxAt: Int64, askedAt: Date) -> Int64 {
        guard maxAt > 0 else { return 0 }
        // Already past: nothing ahead is taken, but a limit is still known.
        return max(1, maxAt - microseconds(askedAt))
    }

    /// The latest time the scheduler takes as of `now`; 0 for no limit known.
    static func maxAt(horizon: Int64, now: Date) -> Int64 {
        horizon > 0 ? microseconds(now) + horizon : 0
    }

    /// Whether a picked time can be scheduled: ahead of now and not past the
    /// scheduler's horizon (`maxAt`, 0 for none known). `nil` when fine.
    static func problem(at: Int64, now: Date, maxAt: Int64) -> String? {
        if at <= microseconds(now) {
            return String(localized: "Chat.schedule.pastTime", defaultValue: "Pick a time in the future")
        }
        if maxAt > 0, at > maxAt {
            return tooFar
        }
        return nil
    }

    /// Why "Schedule message…" is greyed, in words; `nil` when it can be used.
    static func unavailableReason(_ support: TackyTypes.ScheduleSupport?, forwarding: Bool = false) -> String? {
        if forwarding {
            return String(localized: "Chat.schedule.unavailable.forward", defaultValue: "A forward cannot be scheduled")
        }
        guard let support else {
            return String(localized: "Chat.schedule.unavailable.checking", defaultValue: "Checking whether this chat can be scheduled…")
        }
        if support.supported { return nil }
        switch support.reason {
        case "secret":
            return String(localized: "Chat.schedule.unavailable.secret", defaultValue: "Secret chats cannot be scheduled")

        case "pm":
            return String(localized: "Chat.schedule.unavailable.pm", defaultValue: "Private messages in a room cannot be scheduled")

        case "not_subscribed":
            return String(localized: "Chat.schedule.unavailable.notSubscribed", defaultValue: "Subscribed rooms only")

        case "offline":
            return String(localized: "Chat.schedule.unavailable.offline", defaultValue: "Available once you are online")

        case "matrix":
            return String(localized: "Chat.schedule.unavailable.matrix", defaultValue: "Encrypted Matrix chats cannot be scheduled")

        default:
            return String(localized: "Chat.schedule.unavailable.server", defaultValue: "Your server cannot schedule messages")
        }
    }

    /// A scheduling refused, in words: the scheduler's errorcodes as libtacky
    /// words them, else its own text.
    static func refusalText(_ error: any Error) -> String {
        let why = (error as? TackyError)?.backendMessage ?? XMPPError.from(error).message
        func says(_ pattern: String) -> Bool {
            why.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
        if says("past what the scheduler takes|too-far|TOO_FAR") { return tooFar }
        if says("as many scheduled messages|too-many|TOO_MANY") {
            return String(localized: "Chat.schedule.refused.tooMany", defaultValue: "Too many scheduled messages already")
        }
        if says("MUC/Sub subscriber") {
            return String(
                localized: "Chat.schedule.refused.notSubscribed",
                defaultValue: "Scheduling works only in groups you are subscribed to"
            )
        }
        if says("keys are still being fetched|NOT_READY") {
            return String(
                localized: "Chat.schedule.refused.keys",
                defaultValue: "Still fetching the encryption keys. Try again in a moment"
            )
        }
        return String(localized: "Chat.schedule.refused.other", defaultValue: "Could not schedule the message: \(why)")
    }

    /// When it goes, in words: "Today at 18:00", "Tomorrow at 9:00", else the day and the time.
    static func laterLabel(_ at: Int64, now: Date, calendar: Calendar = .current) -> String {
        let date = date(at)
        let time = date.formatted(.dateTime.hour().minute())
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Chat.schedule.todayAt", defaultValue: "Today at \(time)")
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(localized: "Chat.schedule.tomorrowAt", defaultValue: "Tomorrow at \(time)")
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let day = sameYear
            ? date.formatted(.dateTime.weekday(.wide).day().month(.wide))
            : date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
        return String(localized: "Chat.schedule.dayAt", defaultValue: "\(day) at \(time)")
    }

    /// A day's heading over the list: "Today", "Tomorrow", else the weekday and the date.
    static func dayLabel(_ at: Int64, now: Date, calendar: Calendar = .current) -> String {
        let date = date(at)
        if calendar.isDate(date, inSameDayAs: now) {
            return String(localized: "Chat.schedule.today", defaultValue: "Today")
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return String(localized: "Chat.schedule.tomorrow", defaultValue: "Tomorrow")
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    /// The list, already by its time, cut into one run per local day.
    static func days(of messages: [ScheduledMessage], calendar: Calendar = .current) -> [[ScheduledMessage]] {
        var out: [[ScheduledMessage]] = []
        for message in messages {
            if let last = out.last?.last, calendar.isDate(last.date, inSameDayAs: message.date) {
                out[out.count - 1].append(message)
            } else {
                out.append([message])
            }
        }
        return out
    }

    private static var tooFar: String {
        String(localized: "Chat.schedule.tooFar", defaultValue: "That time is too far ahead to schedule")
    }
}
