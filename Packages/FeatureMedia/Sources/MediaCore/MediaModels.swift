import AnotherModels
import Foundation
import Observation

public extension MediaItem {
    /// What the viewer shows and the Media tab holds.
    static let visualKinds: Set<Attachment.Kind> = [.image, .video, .gif, .sticker, .videoNote]

    /// The cells a page of messages makes in a tab: each attachment of the
    /// tab's kind, or each link of a message's text.
    static func items(of messages: [MessageItem], kind: MediaKind) -> [MediaItem] {
        messages.flatMap { message -> [MediaItem] in
            if kind == .links { return links(in: message).map { MediaItem(message: message, link: $0) } }
            return message.attachments.indices
                .filter { belongs(message.attachments[$0].kind, to: kind) }
                .map { MediaItem(message: message, index: $0) }
        }
    }

    static func belongs(_ attachment: Attachment.Kind, to kind: MediaKind) -> Bool {
        switch kind {
        case .media: visualKinds.contains(attachment)
        case .files: attachment == .file
        case .voice: attachment == .voice || attachment == .audio
        case .links: false
        }
    }

    /// The message's links: its previews', then any other the text spells
    /// out, each once, without the sentence's closing punctuation.
    static func links(in message: MessageItem) -> [URL] {
        var seen = Set<String>()
        let spelled = message.body.matches(of: /https?:\/\/[^\s<>"]+/).compactMap { match -> URL? in
            let text = String(match.output).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}'"))
            return URL(string: text)
        }
        return (message.links.map(\.url) + spelled).filter { seen.insert($0.absoluteString).inserted }
    }
}

/// A month of a gallery, newest first.
public struct MonthSection: Identifiable, Hashable, Sendable {
    public var id: Date { month }
    /// The month's first moment.
    public var month: Date
    public var items: [MediaItem]

    /// Items in the order given (newest first), cut where the month changes.
    public static func months(_ items: [MediaItem], calendar: Calendar = .current) -> [MonthSection] {
        var sections: [MonthSection] = []
        for item in items {
            let month = calendar.dateInterval(of: .month, for: item.date)?.start ?? item.date
            if sections.last?.month == month {
                sections[sections.count - 1].items.append(item)
            } else {
                sections.append(MonthSection(month: month, items: [item]))
            }
        }
        return sections
    }
}

/// A chat's gallery: a tab at a time, its pages read as the list nears its
/// end, the counts of every tab.
@MainActor
@Observable
public final class MediaGalleryModel {
    public let chat: ChatID
    public let client: MediaClient
    public private(set) var kind: MediaKind = .media
    public private(set) var counts: [MediaKind: Int] = [:]
    public private(set) var items: [MediaKind: [MediaItem]] = [:]
    public private(set) var isLoading = false
    public var error: String?
    private var ended = Set<MediaKind>()
    private var oldest: [MediaKind: Int64] = [:]

    public init(chat: ChatID, client: MediaClient) {
        self.chat = chat
        self.client = client
    }

    public var shown: [MediaItem] { items[kind] ?? [] }
    public var sections: [MonthSection] { MonthSection.months(shown) }
    public var isLoaded: Bool { items[kind] != nil }

    /// The counts and the first page, once.
    public func load() async {
        guard counts.isEmpty else { return }
        counts = await client.counts(chat)
        if items[kind] == nil { await loadMore() }
    }

    public func show(_ kind: MediaKind) async {
        self.kind = kind
        if items[kind] == nil { await loadMore() }
    }

    /// The next page when `item` is near the end of what is shown.
    public func loadMore(after item: MediaItem) async {
        guard let place = shown.firstIndex(of: item), place >= shown.count - 8 else { return }
        await loadMore()
    }

    public func loadMore() async {
        let kind = kind
        guard !isLoading, !ended.contains(kind) else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let messages = try await client.page(chat, kind, oldest[kind])
            guard let last = messages.last else {
                ended.insert(kind)
                items[kind, default: []] += []
                return
            }
            oldest[kind] = last.key
            let known = Set(items[kind, default: []].map(\.id))
            items[kind, default: []] += MediaItem.items(of: messages, kind: kind).filter { !known.contains($0.id) }
        } catch is CancellationError {
        } catch {
            ended.insert(kind)
            items[kind, default: []] += []
            self.error = error.localizedDescription
        }
    }
}

/// The pictures and videos of a chat one at a time, oldest to the left;
/// older pages come in as the reader nears the oldest.
@MainActor
@Observable
public final class MediaViewerModel: Identifiable {
    public let chat: ChatID
    public let client: MediaClient
    /// Oldest first.
    public private(set) var items: [MediaItem]
    public var selection: MediaItem.ID?
    private var ended = false
    private var isLoading = false
    /// The items are the chat's, not just the opened message's.
    private var located = true

    /// `items` newest first, as a gallery holds them.
    public init(chat: ChatID, client: MediaClient, items: [MediaItem], selection: MediaItem.ID?) {
        self.chat = chat
        self.client = client
        self.items = items.reversed()
        self.selection = selection ?? items.first?.id
    }

    /// The viewer opened on a message's attachment in the chat: that
    /// message's pictures at once, the chat's around them when `locate` finds it.
    public convenience init(chat: ChatID, client: MediaClient, message: MessageItem, index: Int) {
        let own = MediaItem.items(of: [message], kind: .media)
        self.init(chat: chat, client: client, items: own.reversed(), selection: MediaItem(message: message, index: index).id)
        located = false
    }

    public var current: MediaItem? { items.first { $0.id == selection } }

    /// Read the chat's pages, newest first, until the message shown is
    /// among them; then the viewer swipes through the chat. A message
    /// further back than `pages` pages keeps the viewer to its own.
    public func locate(pages: Int = 5) async {
        guard !located, let selection else { return }
        located = true
        var found: [MediaItem] = []
        var before: Int64?
        for _ in 0 ..< pages {
            guard let messages = try? await client.page(chat, .media, before), let last = messages.last else {
                ended = true
                break
            }
            found += MediaItem.items(of: messages, kind: .media)
            before = last.key
            if found.contains(where: { $0.id == selection }) {
                items = found.reversed()
                return
            }
        }
    }

    /// The next older page when the reader is near the oldest shown.
    public func loadOlder(near item: MediaItem.ID?) async {
        guard located, let item, let place = items.firstIndex(where: { $0.id == item }), place < 3, !ended, !isLoading, let oldest = items.first else { return }
        isLoading = true
        defer { isLoading = false }
        guard let messages = try? await client.page(chat, .media, oldest.message.key), !messages.isEmpty else {
            ended = true
            return
        }
        let known = Set(items.map(\.id))
        items = MediaItem.items(of: messages, kind: .media).filter { !known.contains($0.id) }.reversed() + items
    }
}
