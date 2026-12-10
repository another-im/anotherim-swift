import Foundation

/// The built-in hats of a room with channels (mux-perm-0) and what a hat is called.
enum Muc2Hat {
    static let prefix = "https://ns.another.im/mux/hat/"
    static let everyone = prefix + "everyone"
    static let member = prefix + "member"
    static let moderator = prefix + "moderator"
    static let admin = prefix + "admin"
    static let owner = prefix + "owner"

    static func isBuiltIn(_ uri: String) -> Bool {
        uri.hasPrefix(prefix)
    }

    /// The built-in ones in words, a room's own by its title in `own`, else by the end of its URI
    /// (anotherim-js views/mux-notify.ts `hatTitle`).
    static func title(_ uri: String, own: [TackyTypes.Hat] = []) -> String {
        switch uri {
        case everyone: String(localized: "Muc2.hat.everyone", defaultValue: "Everyone")
        case member: String(localized: "Muc2.hat.member", defaultValue: "Members")
        case moderator: String(localized: "Muc2.hat.moderator", defaultValue: "Moderators")
        case admin: String(localized: "Muc2.hat.admin", defaultValue: "Admins")
        case owner: String(localized: "Muc2.hat.owner", defaultValue: "Owners")

        default:
            own.first(where: { $0.uri == uri }).map(\.title).flatMap { $0.isEmpty ? nil : $0 }
                ?? uri.split(whereSeparator: { "/#:".contains($0) }).last.map(String.init) ?? uri
        }
    }
}

/// What of a channel the service delivers to us (mux-0 §8.2): every message, mentions, nothing. The
/// service's rule, apart from a chat's own mute (`ChatNotifyLevel`).
enum Muc2Level {
    static let all = ["all", "mentions", "none"]

    /// `presence` delivers everything, as `all` does; anything else unknown is nothing.
    static func shown(_ level: String?) -> String {
        switch level {
        case "all", "presence": "all"
        case "mentions": "mentions"
        default: "none"
        }
    }

    static func title(_ level: String) -> String {
        switch level {
        case "all": String(localized: "Muc2.notify.all", defaultValue: "All messages")
        case "mentions": String(localized: "Muc2.notify.mentions", defaultValue: "Mentions")
        default: String(localized: "Muc2.notify.none", defaultValue: "Nothing")
        }
    }
}

/// What we may do in a room with channels, from our permissions there (`administrator` holds them all);
/// a permission not known yet reads as no.
struct Muc2Abilities: Equatable {
    /// The room keeps rules of default notifications (its disco#info).
    static let defaultsFeature = "https://ns.another.im/mux/0#default-subscriptions"

    let allow: Set<String>
    let isOwner: Bool
    let keepsDefaults: Bool

    func can(_ permission: String) -> Bool {
        allow.contains(permission) || allow.contains("administrator")
    }

    /// Room settings: its own fields, or its default notifications alone (anotherim-js views/mux.ts).
    var opensSettings: Bool {
        can("manage-room") || (can("manage-channels") && keepsDefaults)
    }

    var editsDefaults: Bool {
        keepsDefaults && (can("manage-room") || can("manage-channels"))
    }
}
