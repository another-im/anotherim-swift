import Foundation

// Scheduled messages (https://ns.another.im/schedule/0, libtacky 1.1.4; HANDBOOK
// §schedule): a message written now and sent later by the chat's scheduler,
// the account's server or a gateway that holds it in its own network. Until
// its time it is a row of `schedule list`, never of the history; `message
// send -at` hands it over, and the `schedule` module lists, changes, cancels
// and sends it early. In TackyAPI's style, apart from TackyAPI.swift.

/// One row of `schedule list`: a message of ours as it will go, with when.
struct ScheduledMessage: Equatable, Sendable, Identifiable {
    /// The row as the history would hold it: its words, files and status.
    let message: TackyMessage
    /// When the scheduler sends it, microseconds since the epoch.
    let scheduledAt: Int64
    /// The scheduler's id for it, `""` while it has not been taken.
    let scheduleID: String
    /// Sent quietly (https://ns.another.im/silent/0): the recipient gets no sound.
    let silent: Bool

    /// A scheduled row has no `id` (HANDBOOK Message.id): the scheduler names it by its stamp.
    var id: Int64 { message.timestamp }

    var timestamp: Int64 { message.timestamp }

    /// `uploading` (its files going up), `pending` (on its way to the
    /// scheduler), `scheduled`, or `failed` with `error`.
    var status: String { message.serverStatus }

    var isFailed: Bool { status == "failed" }

    var isUploading: Bool { status == "uploading" }

    /// What the scheduler or the upload said of a failed one.
    var error: String { message.error }

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(scheduledAt) / 1_000_000)
    }

    /// Only words can be changed (`schedule edit -body`): a file, a sticker
    /// or a place is sent as it is.
    var isEditable: Bool {
        message.attachments.isEmpty
            && !message.raw["sticker"].boolValue
            && (message.content?.type ?? .text) == .text
    }

    init(_ value: JSONValue) {
        message = TackyMessage(value)
        scheduledAt = value["scheduled_at"].int64Value
        scheduleID = value["schedule_id"].stringValue
        silent = value["silent"].boolValue
    }
}

extension TackyAPI {
    /// Whether the chat's messages can be scheduled, and the latest time its
    /// scheduler takes (`max_at`); `reason` says why not.
    func scheduleSupported(_ acc: String, chat: String) async throws -> TackyTypes.ScheduleSupport {
        try await backend.call(TackyWire.Schedule.supported(acc: acc, chat: chat))
    }

    /// The chat's scheduled messages, by their time.
    func scheduleList(_ acc: String, chat: String) async throws -> [ScheduledMessage] {
        try await backend.request(TackyWire.Schedule.list(acc: acc, chat: chat)).arrayValue
            .map(ScheduledMessage.init)
            .sorted { ($0.scheduledAt, $0.timestamp) < ($1.scheduledAt, $1.timestamp) }
    }

    /// The scheduler releases it now; it reaches the history when its copy comes back.
    func scheduleSendNow(_ acc: String, chat: String, timestamp: Int64) async throws {
        _ = try await backend.request(TackyWire.Schedule.sendNow(acc: acc, chat: chat, timestamp: timestamp))
    }

    /// The scheduler deletes it: it is never sent.
    func scheduleCancel(_ acc: String, chat: String, timestamp: Int64) async throws {
        _ = try await backend.request(TackyWire.Schedule.cancel(acc: acc, chat: chat, timestamp: timestamp))
    }

    /// A new time (microseconds), new words, or both.
    func scheduleEdit(_ acc: String, chat: String, timestamp: Int64, at: Int64? = nil, body: String? = nil) async throws {
        _ = try await backend.request(TackyWire.Schedule.edit(acc: acc, chat: chat, timestamp: timestamp, at: at, body: body))
    }

    /// `message send` with `at`: the message is built and encrypted as a
    /// send is, then handed to the chat's scheduler instead of written.
    /// Answers the stored row's stamp, the key `schedule list` names it by.
    func messageSchedule(
        _ acc: String,
        chat: String,
        body: String,
        at: Int64,
        replyToTimestamp: Int64? = nil,
        mentions: [TackyTypes.Mention] = [],
        silent: Bool = false,
        linkPreview: Bool? = nil
    ) async throws -> Int64 {
        try await backend.call(TackyWire.Message.send(
            acc: acc,
            body: body,
            chat: chat,
            at: at,
            linkPreview: linkPreview,
            mentions: mentions.isEmpty ? nil : mentions,
            replyToTs: replyToTimestamp,
            silent: silent ? true : nil
        ))
    }
}
