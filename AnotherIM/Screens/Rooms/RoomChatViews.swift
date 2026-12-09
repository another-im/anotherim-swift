import SwiftUI

// The pieces a group chat adds to the chat screen (GROUPCHATS-SPEC.md §5.4);
// its banner and gate are the chat's own (UI/Chat).

/// The rank words (§3.4), text so they read without colour (§5.8).
enum RoomRankBadge {
    static func title(_ rank: RoomRank) -> String? {
        switch rank {
        case .owner: return String(localized: "Rooms.rank.owner", defaultValue: "Owner")
        case .admin: return String(localized: "Rooms.rank.admin", defaultValue: "Admin")
        case .moderator: return String(localized: "Rooms.rank.moderator", defaultValue: "Moderator")
        case .visitor: return String(localized: "Rooms.rank.visitor", defaultValue: "Reader")
        case .participant, .none: return nil
        }
    }
}
