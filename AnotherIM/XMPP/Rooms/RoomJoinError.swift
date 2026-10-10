import Foundation

/// Why a room did not take us in (GROUPCHATS-SPEC.md §3.2), read off the
/// words the backend reports (`ChatEntry.room_reason`, `muc Error`, a
/// refused `muc join`): XEP-0045's error conditions, as tacky passes them
/// through, and the other servers' plain phrasings of the same.
enum RoomJoinError: Equatable, Sendable {
    /// `not-authorized`: the room wants a password (or a different one).
    case passwordRequired
    /// `conflict`: someone in the room has the nick.
    case nickConflict
    /// `registration-required`: members only, and we are not one.
    case membersOnly
    /// `forbidden`: we are banned.
    case banned
    /// `item-not-found` / `gone`: no such room (or it was destroyed).
    case notFound
    /// `service-unavailable`: the room is full, or not taking anyone.
    case unavailable
    /// `remote-server-timeout` / `remote-server-not-found`: the room did not answer.
    case timeout
    /// `not-allowed`: the room may not be made (creation refused) or entered.
    case notAllowed
    /// Anything else, in the backend's words.
    case other(String)

    init(_ text: String) {
        // Whole words only: "full" is not in "successfully", "gone" not in "undergone".
        func has(_ words: String...) -> Bool { words.contains { RoomMentions.containsWord($0, in: text) } }
        if has("not-authorized", "password") {
            self = .passwordRequired
        } else if has("conflict", "nickname is in use", "nick is in use", "already in use") {
            self = .nickConflict
        } else if has("registration-required", "members-only", "members only", "membership") {
            self = .membersOnly
        } else if has("forbidden", "banned", "outcast") {
            self = .banned
        } else if has("item-not-found", "gone", "does not exist", "not found") {
            self = .notFound
        } else if has("remote-server-timeout", "remote-server-not-found", "timeout", "timed out") {
            self = .timeout
        } else if has("service-unavailable", "maximum number", "full") {
            self = .unavailable
        } else if has("not-allowed") {
            self = .notAllowed
        } else {
            self = .other(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    /// The line the chat and the join sheet show.
    var message: String {
        switch self {
        case .passwordRequired:
            return String(localized: "Rooms.join.error.password", defaultValue: "This group needs a password.")

        case .nickConflict:
            return String(localized: "Rooms.join.error.nick", defaultValue: "Someone in this group already uses that nickname.")

        case .membersOnly:
            return String(localized: "Rooms.join.error.membersOnly", defaultValue: "This group is for members only.")

        case .banned:
            return String(localized: "Rooms.join.error.banned", defaultValue: "You are banned from this group.")

        case .notFound:
            return String(localized: "Rooms.join.error.notFound", defaultValue: "This group does not exist.")

        case .unavailable:
            return String(localized: "Rooms.join.error.unavailable", defaultValue: "The group is not taking anyone right now.")

        case .timeout:
            return String(localized: "Rooms.join.error.timeout", defaultValue: "The group did not answer.")

        case .notAllowed:
            return String(localized: "Rooms.join.error.notAllowed", defaultValue: "The server does not allow this.")

        case .other(let text):
            return text.isEmpty
                ? String(localized: "Rooms.join.error.generic", defaultValue: "Could not join the group.")
                : String(localized: "Rooms.join.error.withReason", defaultValue: "Could not join: \(text)")
        }
    }

    /// Worth a plain "Try again" (`bookmarks force_join`): the cause may pass.
    var isRetryable: Bool {
        switch self {
        case .timeout, .unavailable, .other: return true
        default: return false
        }
    }

    /// A free nick to try after a conflict: `anna` → `anna_`, `anna_` → `anna2`,
    /// `anna2` → `anna3`; never empty.
    static func suggestedNick(after nick: String) -> String {
        let trimmed = nick.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "guest" }
        let digits = trimmed.reversed().prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, let number = Int(String(digits.reversed())), digits.count < trimmed.count {
            return String(trimmed.dropLast(digits.count)) + String(number + 1)
        }
        if trimmed.hasSuffix("_") {
            return String(trimmed.dropLast()) + "2"
        }
        return trimmed + "_"
    }
}
