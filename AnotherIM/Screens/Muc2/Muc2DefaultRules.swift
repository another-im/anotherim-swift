import Foundation

/// A rule list's words and edits: who a hat is, what a level reads, one rule in place of another.
enum Muc2DefaultRules {
    /// The built-in hats a rule may name, in the order offered; the room's own follow.
    static let builtIn = [Muc2Hat.everyone, Muc2Hat.member, Muc2Hat.moderator, Muc2Hat.admin]
    static let joinModels = ["open", "knock", "invite", "closed"]

    static func joinModel(_ model: String) -> String {
        switch model {
        case "open": String(localized: "Muc2.settings.open", defaultValue: "Anyone can join")
        case "knock": String(localized: "Muc2.settings.knock", defaultValue: "Ask to join")
        case "closed": String(localized: "Muc2.settings.closed", defaultValue: "Closed")
        default: String(localized: "Muc2.settings.invite", defaultValue: "Invite only")
        }
    }

    /// The list with `rule` in place of the one for its hat and category, or added at the end.
    static func with(_ rules: [TackyTypes.MuxDefaultRule], _ rule: TackyTypes.MuxDefaultRule) -> [TackyTypes.MuxDefaultRule] {
        let key = { (rule: TackyTypes.MuxDefaultRule) in "\(rule.hat)\n\(rule.category ?? "")" }
        guard let index = rules.firstIndex(where: { key($0) == key(rule) }) else { return rules + [rule] }
        var out = rules
        out[index] = rule
        return out
    }
}
