import Foundation

/// What the row's buttons show of our presses.
struct ChatQuickMark: Equatable, Sendable {
    /// its replies can be chosen: the chat's newest message suggests them
    var isLive = false
    /// the action sent as a message, of a row that came encrypted: shown in place of its buttons
    var chosen = ""
    /// the action pressed and not answered yet
    var waiting = ""
}

/// Our presses on this visit, by row id.
struct ChatQuickPresses: Equatable {
    struct Press: Equatable {
        let action: String
        /// tells a second press of the same button from the first
        let number: Int
    }

    /// told to the sender, not answered yet
    var waiting: [String: Press] = [:]
    /// sent as a message whose own row may not be here yet
    var sent: [String: String] = [:]
    /// the rows whose replies were answered, their answer's row maybe not here yet
    var answered: Set<String> = []
}

/// XEP-0439 Quick Responses (anotherim-js state/quick-responses.ts): a bot's keyboards. Actions are buttons on any
/// message, old or new; responses are canned replies, live on the chat's newest received message alone.
enum ChatQuickResponses {
    /// none on our own or a retracted message, nor on a room's encrypted one, whose press would go to every member
    static func actions(of message: TackyMessage, isRoom: Bool) -> [TackyTypes.QuickAction] {
        guard !message.isOutgoing, !message.retracted, !isRoom || message.encryption.isEmpty else { return [] }
        return message.actions
    }

    /// never in a room, where choosing one would write to every member
    static func responses(of message: TackyMessage, isRoom: Bool) -> [TackyTypes.QuickResponse] {
        guard !isRoom, !message.isOutgoing, !message.retracted else { return [] }
        return message.responses
    }

    static func offers(_ message: TackyMessage, isRoom: Bool) -> Bool {
        !actions(of: message, isRoom: isRoom).isEmpty || !responses(of: message, isRoom: isRoom).isEmpty
    }

    /// The row whose responses are live: the newest received message with words or buttons, unless it suggests none, we
    /// wrote after it, or the newest rows are not here to say.
    static func responding(_ items: [ChatScreenItem], isRoom: Bool, atTail: Bool) -> TackyMessage? {
        guard !isRoom, atTail else { return nil }
        for message in items.reversed().lazy.compactMap(\.message) where !message.retracted {
            let hasWords = !message.body.isEmpty
            if message.isOutgoing {
                if hasWords || !message.attachments.isEmpty { return nil }
            } else if hasWords || offers(message, isRoom: isRoom) {
                return message.responses.isEmpty ? nil : message
            }
        }
        return nil
    }

    /// The marks of the rows that have one, by stamp; empty for a chat without buttons.
    static func marks(_ items: [ChatScreenItem], isRoom: Bool, atTail: Bool, presses: ChatQuickPresses) -> [Int64: ChatQuickMark] {
        var marks: [Int64: ChatQuickMark] = [:]
        var sealed: [Int64: TackyMessage] = [:]
        for message in items.lazy.compactMap(\.message) {
            // our reply to an encrypted row in a button's words is that button pressed, on whichever device
            if message.isOutgoing, !message.retracted, let asked = sealed[message.replyToTimestamp],
               let action = asked.actions.first(where: { $0.label == message.body }) {
                marks[asked.timestamp, default: ChatQuickMark()].chosen = action.id
            }
            guard !actions(of: message, isRoom: isRoom).isEmpty else { continue }
            if !message.encryption.isEmpty { sealed[message.timestamp] = message }
            if let sent = presses.sent[message.rowID], message.actions.contains(where: { $0.id == sent }) {
                marks[message.timestamp, default: ChatQuickMark()].chosen = sent
            }
            if let press = presses.waiting[message.rowID] {
                marks[message.timestamp, default: ChatQuickMark()].waiting = press.action
            }
        }
        if let live = responding(items, isRoom: isRoom, atTail: atTail), !presses.answered.contains(live.rowID) {
            marks[live.timestamp, default: ChatQuickMark()].isLive = true
        }
        return marks
    }

    /// What a response sends, where its label says something else: nobody sends words they did not see.
    static func shownValue(_ response: TackyTypes.QuickResponse) -> String {
        func plain(_ text: String) -> String {
            text.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
        }
        return plain(response.label) == plain(response.value) ? "" : response.value
    }

    /// The sender would not take a press: in its own words, else its condition's.
    static func refusal(condition: String, text: String) -> String {
        let said = text.withoutInvisibleControls.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let why = said.isEmpty ? words(for: condition) : said.count > longestReason ? said.prefix(longestReason - 1) + "…" : said
        return why.isEmpty
            ? String(localized: "Chat.quick.refused", defaultValue: "Refused")
            : String(localized: "Chat.quick.refusedWhy", defaultValue: "Refused: \(why)")
    }

    private static let longestReason = 200

    /// anotherim-js reason.ts `conditionWords`
    private static func words(for condition: String) -> String {
        switch condition {
        case "not-allowed", "forbidden": String(localized: "Chat.quick.why.notAllowed", defaultValue: "Not allowed")
        case "not-authorized": String(localized: "Chat.quick.why.notAuthorized", defaultValue: "Not authorized")
        case "item-not-found": String(localized: "Chat.quick.why.notFound", defaultValue: "Not found")
        case "service-unavailable": String(localized: "Chat.quick.why.notAvailable", defaultValue: "Not available")
        case "remote-server-not-found": String(localized: "Chat.quick.why.serverNotFound", defaultValue: "Server not found")
        case "remote-server-timeout": String(localized: "Chat.quick.why.serverTimeout", defaultValue: "The server did not answer")
        case "resource-constraint": String(localized: "Chat.quick.why.serverBusy", defaultValue: "The server is busy")
        case "policy-violation": String(localized: "Chat.quick.why.serverRules", defaultValue: "Against the server's rules")
        case "bad-request": String(localized: "Chat.quick.why.badRequest", defaultValue: "Request not understood")
        case "conflict": String(localized: "Chat.quick.why.conflict", defaultValue: "Already in use")
        case "not-acceptable": String(localized: "Chat.quick.why.notAccepted", defaultValue: "Not accepted")
        case "feature-not-implemented": String(localized: "Chat.quick.why.notSupported", defaultValue: "Not supported")
        case "internal-server-error": String(localized: "Chat.quick.why.serverError", defaultValue: "Server error")
        default: ""
        }
    }
}
