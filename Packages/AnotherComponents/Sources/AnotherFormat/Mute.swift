import Foundation

/// How long a chat stays quiet.
public enum MuteDuration: Hashable, Sendable, CaseIterable {
    case hour, eightHours, day, forever

    /// Seconds; nil for until it is turned back on.
    public var seconds: Int? {
        switch self {
        case .hour: 3600
        case .eightHours: 28800
        case .day: 86400
        case .forever: nil
        }
    }
}

/// What a room tells about: everything, mentions only (the default for a
/// muted room), or nothing.
public enum NotifyLevel: String, Hashable, Sendable {
    case all, mentions, none
}
