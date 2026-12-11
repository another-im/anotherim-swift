import Foundation
import XCTest
@testable import AnotherIM

/// Scheduled messages (urn:tacky:schedule:0; web `state/schedule.ts`,
/// `views/schedule-sheet.ts`): the sheet's presets and checks, the reasons
/// "Schedule message…" is greyed, the refusals in words, the `schedule`
/// frames, and the per-chat list kept by `schedule <Changed>`.
@MainActor
final class ScheduleTests: XCTestCase {
    private static let account = "me@example.org"
    private static let chat = "lena@example.org"

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .gmt
        return calendar
    }

    /// 2026-11-10 15:30:00 UTC.
    private let now = Date(timeIntervalSince1970: 1_794_324_600)

    // MARK: - Rules

    func testPresetsAreAnHourEightHoursAndTomorrowAtNine() throws {
        let presets = ScheduleRules.presets(now: now, calendar: utc)
        let nowUS = ScheduleRules.microseconds(now)
        XCTAssertEqual(presets.inOneHour, nowUS + 3_600_000_000)
        XCTAssertEqual(presets.inEightHours, nowUS + 8 * 3_600_000_000)
        let morning = ScheduleRules.date(presets.tomorrowMorning)
        XCTAssertEqual(utc.dateComponents([.day, .hour, .minute], from: morning), DateComponents(day: 11, hour: 9, minute: 0))

        // Late in the evening "tomorrow" is still the next calendar day.
        let lateNight = try XCTUnwrap(utc.date(bySettingHour: 23, minute: 50, second: 0, of: now))
        let late = ScheduleRules.date(ScheduleRules.presets(now: lateNight, calendar: utc).tomorrowMorning)
        XCTAssertEqual(utc.dateComponents([.day, .hour], from: late), DateComponents(day: 11, hour: 9))
    }

    func testAPickedTimeMustBeAheadAndWithinTheHorizon() {
        let nowUS = ScheduleRules.microseconds(now)
        XCTAssertEqual(ScheduleRules.problem(at: nowUS, now: now, maxAt: 0), "Pick a time in the future")
        XCTAssertEqual(ScheduleRules.problem(at: nowUS - 1, now: now, maxAt: 0), "Pick a time in the future")
        XCTAssertNil(ScheduleRules.problem(at: nowUS + 60_000_000, now: now, maxAt: 0))
        let maxAt = nowUS + 3_600_000_000
        XCTAssertNil(ScheduleRules.problem(at: maxAt, now: now, maxAt: maxAt))
        XCTAssertEqual(ScheduleRules.problem(at: maxAt + 1, now: now, maxAt: maxAt), "That time is too far ahead to schedule")
    }

    func testTheMenuItemIsGreyedWithTheSchedulersReason() {
        func reason(_ supported: Bool, _ why: String) -> String? {
            ScheduleRules.unavailableReason(TackyTypes.ScheduleSupport(maxAt: 0, reason: why, supported: supported))
        }
        XCTAssertNil(reason(true, ""))
        XCTAssertEqual(reason(false, "unsupported"), "Your server cannot schedule messages")
        XCTAssertEqual(reason(false, "not_subscribed"), "Subscribed rooms only")
        XCTAssertEqual(reason(false, "pm"), "Private messages in a room cannot be scheduled")
        XCTAssertEqual(reason(false, "offline"), "Available once you are online")
        XCTAssertEqual(reason(false, "secret"), "Secret chats cannot be scheduled")
        XCTAssertEqual(reason(false, "something-new"), "Your server cannot schedule messages")
        XCTAssertEqual(ScheduleRules.unavailableReason(nil), "Checking whether this chat can be scheduled…")
        XCTAssertEqual(
            ScheduleRules.unavailableReason(TackyTypes.ScheduleSupport(maxAt: 1, reason: "", supported: true), forwarding: true),
            "A forward cannot be scheduled"
        )
    }

    func testRefusalsAreWordedFromTheSchedulersCodes() {
        XCTAssertEqual(ScheduleRules.refusalText(TackyError.backend("SCHEDULE TOO_FAR at is past what the scheduler takes")), "That time is too far ahead to schedule")
        XCTAssertEqual(ScheduleRules.refusalText(TackyError.backend("{SCHEDULE TOO_MANY}")), "Too many scheduled messages already")
        XCTAssertEqual(
            ScheduleRules.refusalText(TackyError.backend("only a MUC/Sub subscriber can schedule")),
            "Scheduling works only in groups you are subscribed to"
        )
        XCTAssertEqual(
            ScheduleRules.refusalText(TackyError.backend("OMEMO NOT_READY")),
            "Still fetching the encryption keys. Try again in a moment"
        )
        XCTAssertEqual(ScheduleRules.refusalText(TackyError.backend("item-not-found")), "Could not schedule the message: item-not-found")
    }

    func testWhenItGoesIsTodayTomorrowOrTheDay() {
        let nowUS = ScheduleRules.microseconds(now)
        XCTAssertTrue(ScheduleRules.laterLabel(nowUS + 3_600_000_000, now: now, calendar: utc).hasPrefix("Today at "))
        XCTAssertTrue(ScheduleRules.laterLabel(nowUS + 24 * 3_600_000_000, now: now, calendar: utc).hasPrefix("Tomorrow at "))
        let later = ScheduleRules.laterLabel(nowUS + 5 * 24 * 3_600_000_000, now: now, calendar: utc)
        XCTAssertFalse(later.hasPrefix("Today") || later.hasPrefix("Tomorrow"), later)
        XCTAssertTrue(later.contains(" at "), later)
        XCTAssertEqual(ScheduleRules.dayLabel(nowUS, now: now, calendar: utc), "Today")
        XCTAssertEqual(ScheduleRules.dayLabel(nowUS + 24 * 3_600_000_000, now: now, calendar: utc), "Tomorrow")
    }

    func testTheListIsCutIntoDays() {
        let nowUS = ScheduleRules.microseconds(now)
        let rows = [0, 1, 24, 25, 72].map { hours in
            Self.row(timestamp: Int64(hours), at: nowUS + Int64(hours) * 3_600_000_000)
        }
        XCTAssertEqual(ScheduleRules.days(of: rows, calendar: utc).map { $0.map(\.timestamp) }, [[0, 1], [24, 25], [72]])
    }

    func testTheHorizonIsASpanFromWhenItWasAsked() {
        let nowUS = ScheduleRules.microseconds(now)
        let week: Int64 = 7 * 86_400 * 1_000_000
        let horizon = ScheduleRules.horizon(maxAt: nowUS + week, askedAt: now)
        XCTAssertEqual(horizon, week)
        // Three days into the connection the whole week is still offered.
        let later = now.addingTimeInterval(3 * 86_400)
        XCTAssertEqual(ScheduleRules.maxAt(horizon: horizon, now: later), ScheduleRules.microseconds(later) + week)
        XCTAssertNil(ScheduleRules.problem(at: nowUS + week + 86_400_000_000, now: later, maxAt: ScheduleRules.maxAt(horizon: horizon, now: later)))
        // No limit known stays none; one already past still limits.
        XCTAssertEqual(ScheduleRules.horizon(maxAt: 0, askedAt: now), 0)
        XCTAssertEqual(ScheduleRules.maxAt(horizon: 0, now: later), 0)
        XCTAssertEqual(ScheduleRules.horizon(maxAt: nowUS - 5, askedAt: now), 1)
    }

    // MARK: - Frames

    func testTheScheduleFramesNameTheChatAndTheRowByItsStamp() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.answerRequests { frame in
            switch (frame.module, frame.method) {
            case ("schedule", "supported"): return ["supported": 1, "max_at": 99, "reason": ""]
            case ("schedule", "list"): return Self.listReply
            case ("message", "send"): return 777
            default: return ""
            }
        }

        let support = try await api.scheduleSupported(Self.account, chat: Self.chat)
        XCTAssertEqual(support.supported, true)
        XCTAssertEqual(support.maxAt, 99)
        XCTAssertEqual(transport.last("schedule", "supported")?.args, ["acc": .string(Self.account), "chat": .string(Self.chat)])

        let rows = try await api.scheduleList(Self.account, chat: Self.chat)
        XCTAssertEqual(rows.map(\.timestamp), [1, 2])
        XCTAssertEqual(rows.map(\.scheduledAt), [100, 200])
        XCTAssertEqual(rows.first?.silent, true)
        XCTAssertEqual(rows.first?.isFailed, true)
        XCTAssertEqual(rows.first?.error, "too far")
        XCTAssertEqual(rows.first?.message.body, "sooner")
        XCTAssertEqual(rows.last?.scheduleID, "b")
        XCTAssertEqual(rows.last?.isEditable, true)

        try await api.scheduleSendNow(Self.account, chat: Self.chat, timestamp: 1)
        XCTAssertEqual(transport.last("schedule", "send_now")?.args, ["acc": .string(Self.account), "chat": .string(Self.chat), "timestamp": 1])
        try await api.scheduleCancel(Self.account, chat: Self.chat, timestamp: 2)
        XCTAssertEqual(transport.last("schedule", "cancel")?.args, ["acc": .string(Self.account), "chat": .string(Self.chat), "timestamp": 2])
        try await api.scheduleEdit(Self.account, chat: Self.chat, timestamp: 2, at: 300)
        XCTAssertEqual(transport.last("schedule", "edit")?.args, ["acc": .string(Self.account), "chat": .string(Self.chat), "timestamp": 2, "at": 300])
        try await api.scheduleEdit(Self.account, chat: Self.chat, timestamp: 2, body: "new")
        XCTAssertEqual(transport.last("schedule", "edit")?.args, ["acc": .string(Self.account), "chat": .string(Self.chat), "timestamp": 2, "body": "new"])

        let stamp = try await api.messageSchedule(Self.account, chat: Self.chat, body: "hi", at: 5_000, replyToID: "r42", silent: true)
        XCTAssertEqual(stamp, 777)
        XCTAssertEqual(
            transport.last("message", "send")?.args,
            ["acc": .string(Self.account), "chat": .string(Self.chat), "body": "hi", "at": 5_000, "reply_to_id": "r42", "silent": 1]
        )
        _ = try await api.messageSchedule(Self.account, chat: Self.chat, body: "plain", at: 6_000)
        XCTAssertEqual(transport.last("message", "send")?.args, ["acc": .string(Self.account), "chat": .string(Self.chat), "body": "plain", "at": 6_000])
    }

    func testChangedIsDecodedWithItsChatAndCount() throws {
        let event = XMPPEvent(TackyEvent(module: "schedule", name: "<Changed>", args: ["acc": .string(Self.account), "chat": "room@conf.example.org", "count": 3]))
        XCTAssertEqual(event.kind, .scheduleChanged(chat: "room@conf.example.org", count: 3))
        XCTAssertEqual(event.account?.rawValue, Self.account)
        let owner = try BareJID(Self.account)
        XCTAssertTrue(ChatSchedule.wants(event, owner: owner, chat: "room@conf.example.org?join"))
        XCTAssertFalse(ChatSchedule.wants(event, owner: owner, chat: "other@conf.example.org?join"))
    }

    private nonisolated static let listReply: JSONValue = [
        ["timestamp": 2, "scheduled_at": 200, "schedule_id": "b", "server_status": "scheduled", "content": ["type": "text", "body": "later"]],
        ["timestamp": 1, "scheduled_at": 100, "schedule_id": "", "server_status": "failed", "error": "too far", "silent": 1,
            "content": ["type": "text", "body": "sooner"]]
    ]

    // MARK: - The chat's list

    func testTheListFollowsChangedAndAChangeIsDrawnBeforeItsAnswer() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        let rows = Locked<[JSONValue]>([
            ["timestamp": 1, "scheduled_at": 100, "server_status": "scheduled", "content": ["type": "text", "body": "one"]],
            ["timestamp": 2, "scheduled_at": 200, "server_status": "scheduled", "content": ["type": "text", "body": "two"]]
        ])
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("schedule", "list"): transport.answer(token, .array(rows.value))
            case ("schedule", "supported"): transport.answer(token, ["supported": 0, "max_at": 0, "reason": "offline"])
            case ("schedule", "edit"): transport.fail(token, "{SCHEDULE TOO_FAR}")
            default: transport.answer(token, "")
            }
        }
        let schedule = ChatSchedule(owner: try BareJID(Self.account), chat: Self.chat, api: { api })

        // Asked while signed out: not kept, asked again later.
        await schedule.askSupport()
        XCTAssertNil(schedule.support)

        await schedule.read()
        XCTAssertEqual(schedule.messages.map(\.timestamp), [1, 2])

        // A refused new time: drawn at once, then the refusal, then the list as it is.
        let first = try XCTUnwrap(schedule.messages.first)
        await schedule.reschedule(first, at: 300)
        XCTAssertEqual(schedule.lastError, "That time is too far ahead to schedule")
        XCTAssertEqual(schedule.messages.map(\.scheduledAt), [100, 200])

        // Sent now: gone from the list before the scheduler's answer comes back as a list.
        rows.value = [rows.value[1]]
        await schedule.sendNow(first)
        XCTAssertEqual(transport.last("schedule", "send_now")?.args["timestamp"], 1)
        XCTAssertEqual(schedule.messages.map(\.timestamp), [2])

        // Nothing left: no read.
        let reads = transport.calls("schedule", "list").count
        await schedule.handle(XMPPEvent(TackyEvent(module: "schedule", name: "Changed", args: ["acc": .string(Self.account), "chat": .string(Self.chat), "count": 0])))
        XCTAssertTrue(schedule.messages.isEmpty)
        XCTAssertEqual(transport.calls("schedule", "list").count, reads)

        // One more somewhere: read again.
        await schedule.handle(XMPPEvent(TackyEvent(module: "schedule", name: "Changed", args: ["acc": .string(Self.account), "chat": .string(Self.chat), "count": 1])))
        XCTAssertEqual(schedule.messages.map(\.timestamp), [2])
        XCTAssertEqual(transport.calls("schedule", "list").count, reads + 1)
    }

    func testAListInFlightWhenTheLastOneGoesIsNotApplied() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        // The list is held until the test answers it.
        let held = Locked<[JSONValue]>([])
        transport.onSend = { frame in
            guard let token = frame.token, frame.module == "schedule", frame.method == "list" else { return }
            held.value.append(token)
        }
        let schedule = ChatSchedule(owner: try BareJID(Self.account), chat: Self.chat, api: { api })

        let reading = Task { await schedule.read() }
        await waitUntil { held.value.count == 1 }
        // Sent meanwhile: the scheduler says none is left.
        await schedule.handle(XMPPEvent(TackyEvent(module: "schedule", name: "Changed", args: ["acc": .string(Self.account), "chat": .string(Self.chat), "count": 0])))
        transport.answer(try XCTUnwrap(held.value.first), Self.listReply)
        await reading.value
        XCTAssertTrue(schedule.messages.isEmpty, "the stale list does not bring the sent one back")
    }

    private static func row(timestamp: Int64, at: Int64) -> ScheduledMessage {
        ScheduledMessage(["timestamp": .number(Double(timestamp)), "scheduled_at": .number(Double(at)), "content": ["type": "text", "body": "x"]])
    }
}

/// A value the transport's thread and the test share.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

extension ScheduleTests {
    /// back online the scheduler is asked again with its last answer kept meanwhile: the same answer publishes
    /// nothing, where the answer taken away and given back redrew the chat twice
    func testTheSameSupportAgainOnReconnectPublishesNothing() async throws {
        let (backend, transport) = try await makeBackend()
        let api = TackyAPI(backend: backend)
        transport.onSend = { [weak transport] frame in
            guard let transport, let token = frame.token else { return }
            switch (frame.module, frame.method) {
            case ("schedule", "supported"): transport.answer(token, ["supported": 1, "max_at": 0, "reason": ""])
            case ("schedule", "list"): transport.answer(token, .array([]))
            default: transport.answer(token, "")
            }
        }
        let schedule = ChatSchedule(owner: try BareJID(Self.account), chat: Self.chat, api: { api })
        await schedule.askSupport()
        XCTAssertEqual(schedule.support?.supported, true)
        var published = 0
        let watch = schedule.objectWillChange.sink { published += 1 }
        await schedule.handle(XMPPEvent(TackyEvent(module: "conn", name: "State", args: ["acc": .string(Self.account), "state": "connected"])))
        XCTAssertEqual(transport.calls("schedule", "supported").count, 2, "asked again")
        XCTAssertEqual(published, 0)
        XCTAssertEqual(schedule.support?.supported, true)
        watch.cancel()
    }
}
