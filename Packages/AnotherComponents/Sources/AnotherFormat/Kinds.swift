/// What a contact's presence shows.
public enum Presence: Sendable, Hashable {
    case online, away, busy, offline
}

/// Where an outgoing message is.
public enum Delivery: Sendable, Hashable {
    case sending, sent, delivered, read, failed
}
