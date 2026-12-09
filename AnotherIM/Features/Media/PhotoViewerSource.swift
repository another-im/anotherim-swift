import Foundation

/// One picture of a chat as the app's own viewer shows it: the picture, who sent it and when, its words.
struct PhotoViewerItem: Equatable, Sendable {
    let message: TackyMessage
    let attachment: TackyAttachment

    var id: String { "\(message.timestamp):\(attachment.url)" }

    var sender: String {
        if message.isOutgoing { return String(localized: .chatMessageYou) }
        return message.nick.isEmpty ? message.fromJID : message.nick
    }

    /// the message's words, unless they are only the file's address
    var caption: String? {
        let words = message.body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words != attachment.url, words != attachment.httpsURL?.absoluteString else { return nil }
        return words
    }

    static func shows(_ attachment: TackyAttachment) -> Bool {
        attachment.isImage && !attachment.isSticker && !attachment.url.isEmpty && attachment.unreadable.isEmpty
    }
}

/// the chat's pictures, oldest first, read around the opened one and further back on demand
@MainActor
final class PhotoViewerSource {
    private static let pageSize = 60
    private static let maximumPagesToFind = 5

    private(set) var items: [PhotoViewerItem]
    private let api: TackyAPI
    private let owner: BareJID
    private let chat: String
    private var before: Int64?
    private var hasOlder = true
    private var isLoading = true

    init(opened: PhotoViewerItem, api: TackyAPI, owner: BareJID, chat: String) {
        items = [opened]
        self.api = api
        self.owner = owner
        self.chat = chat
    }

    func index(of id: String) -> Int? {
        items.firstIndex { $0.id == id }
    }

    /// pages from the newest down to the opened picture, so newer ones are there too
    func loadAround() async {
        defer { isLoading = false }
        guard let opened = items.first else { return }
        var found: [PhotoViewerItem] = []
        var cursor: Int64?
        for _ in 0 ..< Self.maximumPagesToFind {
            guard let page = await page(before: cursor) else { return }
            found.append(contentsOf: page.items)
            cursor = page.before
            if found.contains(where: { $0.id == opened.id }) {
                items = found.reversed()
                before = cursor
                hasOlder = page.hasMore
                return
            }
            guard page.hasMore else { break }
        }
        before = opened.message.timestamp
        await prependOlder()
    }

    func loadOlder() async {
        guard hasOlder, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await prependOlder()
    }

    private func prependOlder() async {
        guard let page = await page(before: before) else {
            hasOlder = false
            return
        }
        before = page.before
        hasOlder = page.hasMore
        let known = Set(items.map(\.id))
        items.insert(contentsOf: page.items.filter { !known.contains($0.id) }.reversed(), at: 0)
    }

    private struct Page {
        let items: [PhotoViewerItem]
        let before: Int64?
        let hasMore: Bool
    }

    private func page(before: Int64?) async -> Page? {
        guard let rows = try? await api.messageMedia(owner.rawValue, chat: chat, kind: "media", limit: Self.pageSize, before: before) else {
            return nil
        }
        let pictures = rows.filter { !$0.retracted }.flatMap { message in
            message.attachments.filter(PhotoViewerItem.shows).map { PhotoViewerItem(message: message, attachment: $0) }
        }
        return Page(items: pictures, before: rows.last?.timestamp, hasMore: rows.count >= Self.pageSize)
    }
}
