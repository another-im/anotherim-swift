import Foundation

/// A chat's gallery tabs, as `message media` names them.
public enum MediaKind: String, CaseIterable, Hashable, Sendable {
    case media, files, voice, links

    /// The kind `message media` and `media_counts` take.
    public var wire: String {
        switch self {
        case .media: "media"
        case .files: "file"
        case .voice: "audio"
        case .links: "link"
        }
    }
}

/// One cell of a gallery or page of the viewer: an attachment of a
/// message, or a link out of its text.
public struct MediaItem: Identifiable, Hashable, Sendable {
    public var message: MessageItem
    /// The attachment's place among the message's; nil for a link.
    public var index: Int?
    public var link: URL?

    public init(message: MessageItem, index: Int? = nil, link: URL? = nil) {
        (self.message, self.index, self.link) = (message, index, link)
    }

    public var id: String { "\(message.key) \(link?.absoluteString ?? index.map(String.init) ?? "")" }
    public var date: Date { message.date }

    public var attachment: Attachment? {
        guard let index, message.attachments.indices.contains(index) else { return nil }
        return message.attachments[index]
    }
}

/// A chat's media: pages of the messages that carry them, newest first, and
/// the bytes of each attachment (the conversation's, by the file's address).
public struct MediaClient: Sendable {
    /// The page of messages older than `before` (all from the newest when nil).
    public var page: @MainActor @Sendable (_ chat: ChatID, _ kind: MediaKind, _ before: Int64?) async throws -> [MessageItem]
    public var counts: @MainActor @Sendable (_ chat: ChatID) async -> [MediaKind: Int]
    public var media: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ index: Int) async -> MediaState
    public var mediaChanges: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ index: Int) -> AsyncStream<MediaState>
    public var fetchMedia: @MainActor @Sendable (_ chat: ChatID, _ message: MessageItem, _ index: Int) async -> Void

    public init(
        page: @escaping @MainActor @Sendable (ChatID, MediaKind, Int64?) async throws -> [MessageItem],
        counts: @escaping @MainActor @Sendable (ChatID) async -> [MediaKind: Int],
        media: @escaping @MainActor @Sendable (ChatID, MessageItem, Int) async -> MediaState,
        mediaChanges: @escaping @MainActor @Sendable (ChatID, MessageItem, Int) -> AsyncStream<MediaState>,
        fetchMedia: @escaping @MainActor @Sendable (ChatID, MessageItem, Int) async -> Void
    ) {
        (self.page, self.counts, self.media, self.mediaChanges, self.fetchMedia) = (page, counts, media, mediaChanges, fetchMedia)
    }
}
