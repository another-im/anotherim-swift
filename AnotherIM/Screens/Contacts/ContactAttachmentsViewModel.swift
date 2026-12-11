import QuickLook
import SwiftfulRouting
import SwiftUI
import UIKit

// MARK: - Model

enum ContactAttachmentsTab: String, CaseIterable, Identifiable, Sendable {
    case media
    case files
    case voice
    case links

    var id: String {
        rawValue
    }

    /// The `kind` `message media` takes for the tab.
    var queryKind: String {
        switch self {
        case .media: "media"
        case .files: "file"
        case .voice: "audio"
        case .links: "link"
        }
    }

    /// The key of `message media_counts` for the tab's count.
    var countKey: String {
        queryKind
    }
}

/// One cell or row: an attachment of a message, or one link out of its body.
struct ContactAttachmentsItem: Equatable, Identifiable, Sendable {
    let id: String
    let timestamp: Int64
    let chat: BareJID
    let message: TackyMessage
    /// The attachment, or `nil` for a link.
    let attachment: TackyAttachment?
    /// The link, or `""` for an attachment.
    let link: String

    var date: Date {
        dateFromMicroseconds(timestamp)
    }
}

struct ContactAttachmentsSection: Equatable, Identifiable, Sendable {
    let month: Date
    let items: [ContactAttachmentsItem]

    var id: Date {
        month
    }
}

@MainActor
final class ContactAttachmentsViewModel: ObservableObject {
    static let pageSize = 60

    @Published var tab: ContactAttachmentsTab = .media
    @Published private(set) var items: [ContactAttachmentsItem] = []
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var hasMore = true
    @Published private(set) var isLoading = false
    @Published var errorMessage: String?

    let owner: BareJID
    let peerJID: BareJID
    /// a contact's card: its media load by themselves under the bubbles' autofetch rule
    var autoFetches = false {
        didSet {
            if autoFetches, !oldValue { autoFetch(items) }
        }
    }

    private let appEnv: AppEnvironment
    private let attachmentService: AttachmentService?
    private var states: [String: AttachmentState] = [:]
    private var before: Int64?
    private var loadedTab: ContactAttachmentsTab?
    /// each tab's first pages, kept while the card is open, so a swipe shows the next tab's rows at once
    private var pages: [ContactAttachmentsTab: Page] = [:]
    private var preloading: Set<ContactAttachmentsTab> = []
    private var generation = 0
    private var eventsTask: Task<Void, Never>?

    /// The `chat` of the media queries: the peer's bare JID, or a room's `?join` chat.
    let chatJID: String

    init(appEnv: AppEnvironment, owner: BareJID, peerJID: BareJID, chatJID: String? = nil) {
        self.chatJID = chatJID ?? peerJID.rawValue
        self.appEnv = appEnv
        self.owner = owner
        self.peerJID = peerJID
        attachmentService = try? appEnv.attachmentService()
    }

    deinit {
        eventsTask?.cancel()
    }

    /// Items in month sections, newest month first, keeping the rows' order.
    var sections: [ContactAttachmentsSection] {
        let calendar = Calendar.autoupdatingCurrent
        var out: [ContactAttachmentsSection] = []
        var current: (month: Date, items: [ContactAttachmentsItem])?
        for item in items {
            let components = calendar.dateComponents([.year, .month], from: item.date)
            let month = calendar.date(from: components) ?? item.date
            if let open = current, open.month == month {
                current = (month, open.items + [item])
            } else {
                if let open = current {
                    out.append(ContactAttachmentsSection(month: open.month, items: open.items))
                }
                current = (month, [item])
            }
        }
        if let open = current {
            out.append(ContactAttachmentsSection(month: open.month, items: open.items))
        }
        return out
    }

    /// read in a task of the model's own: the form drops the row that carried the view's task as the counts
    /// bring the tabs, and the page asked for from that task was cancelled with it
    func activate() async {
        startAttachmentEvents()
        await Task {
            await loadCounts()
            await loadFirstPageIfNeeded()
        }.value
    }

    /// The first page of the current tab, unless it is already showing, then those of its neighbours, the ones a
    /// swipe shows next.
    func loadFirstPageIfNeeded() async {
        guard loadedTab != tab else { return }
        loadedTab = tab
        generation += 1
        if let page = pages[tab] {
            items = page.items
            before = page.before
            hasMore = page.hasMore
            await refreshStates(for: items)
            autoFetch(items)
        } else {
            items = []
            before = nil
            hasMore = true
            await loadMore()
        }
        let all = ContactAttachmentsTab.allCases
        guard let index = all.firstIndex(of: tab) else { return }
        for near in [index + 1, index - 1] where all.indices.contains(near) {
            await preload(all[near])
        }
    }

    /// a tab's first page read ahead into `pages`, the open tab's rows left as they are
    private func preload(_ tab: ContactAttachmentsTab) async {
        guard pages[tab] == nil, !preloading.contains(tab), let runtime = try? appEnv.xmppRuntime() else { return }
        preloading.insert(tab)
        defer { preloading.remove(tab) }
        guard let rows = try? await runtime.api.messageMedia(owner.rawValue, chat: chatJID, kind: tab.queryKind, limit: Self.pageSize, before: nil),
              pages[tab] == nil
        else { return }
        let incoming = Self.items(of: rows, tab: tab, chat: peerJID)
        pages[tab] = Page(items: incoming, before: rows.last?.timestamp, hasMore: rows.count >= Self.pageSize)
        await refreshStates(for: incoming)
    }

    func loadMore() async {
        guard !isLoading, hasMore else { return }
        isLoading = true
        defer { isLoading = false }
        let generation = generation
        let tab = tab
        do {
            let runtime = try appEnv.xmppRuntime()
            let rows = try await runtime.api.messageMedia(
                owner.rawValue,
                chat: chatJID,
                kind: tab.queryKind,
                limit: Self.pageSize,
                before: before
            )
            guard generation == self.generation else { return }
            hasMore = rows.count >= Self.pageSize
            before = rows.last?.timestamp
            let existing = Set(items.map(\.id))
            let incoming = Self.items(of: rows, tab: tab, chat: peerJID).filter { !existing.contains($0.id) }
            items.append(contentsOf: incoming)
            pages[tab] = Page(items: items, before: before, hasMore: hasMore)
            await refreshStates(for: incoming)
            autoFetch(incoming)
        } catch {
            guard generation == self.generation else { return }
            hasMore = false
            errorMessage = XMPPError.from(error).message
        }
    }

    func state(of attachment: TackyAttachment) -> AttachmentState {
        states[attachment.url] ?? .notLoaded
    }

    func fetch(_ attachment: TackyAttachment) async {
        guard let attachmentService else {
            errorMessage = XMPPError.notRunning.message
            return
        }
        await attachmentService.fetch(attachment, account: owner, chat: peerJID, automatic: false)
    }

    func cancel(_ attachment: TackyAttachment) async {
        await attachmentService?.cancel(attachment, account: owner)
    }

    func remove(_ attachment: TackyAttachment) async {
        await attachmentService?.remove(attachment, account: owner)
    }

    // MARK: - Rows to items

    /// A message with three pictures is three cells; a body with two
    /// addresses is two rows. Kinds a tab does not show are skipped: the
    /// `file` page answers whole rows, and a row's picture belongs to Media.
    static func items(of rows: [TackyMessage], tab: ContactAttachmentsTab, chat: BareJID) -> [ContactAttachmentsItem] {
        var out: [ContactAttachmentsItem] = []
        for message in rows {
            let rowChat = (try? BareJID(chat: message.raw["chat_jid"].stringValue)) ?? (try? BareJID(chat: message.jid)) ?? chat
            let attachments = message.attachments
            for (index, attachment) in attachments.enumerated() {
                guard !attachment.url.isEmpty, tab.shows(attachment) else { continue }
                out.append(ContactAttachmentsItem(
                    id: "\(message.timestamp):\(rowChat.rawValue):\(index)",
                    timestamp: message.timestamp,
                    chat: rowChat,
                    message: message,
                    attachment: attachment,
                    link: ""
                ))
            }
            if tab == .links {
                for (index, link) in extractLinks(message.body, attachments: attachments).enumerated() {
                    out.append(ContactAttachmentsItem(
                        id: "\(message.timestamp):\(rowChat.rawValue):l\(index)",
                        timestamp: message.timestamp,
                        chat: rowChat,
                        message: message,
                        attachment: nil,
                        link: link
                    ))
                }
            }
        }
        return out
    }

    /// The `http://` and `https://` addresses in a body, in order, once each,
    /// with a sentence's trailing punctuation taken off and the message's own
    /// attachment URLs left out (an OOB share repeats its URL in the body).
    static func extractLinks(_ body: String, attachments: [TackyAttachment]) -> [String] {
        guard !body.isEmpty else { return [] }
        var own = Set<String>()
        for attachment in attachments {
            own.insert(attachment.url)
            if let https = attachment.httpsURL?.absoluteString {
                own.insert(https)
            }
        }
        guard let regex = try? NSRegularExpression(pattern: "https?://[^\\s<>\"'`]+", options: [.caseInsensitive]) else { return [] }
        let range = NSRange(body.startIndex ..< body.endIndex, in: body)
        var out: [String] = []
        for match in regex.matches(in: body, options: [], range: range) {
            guard let matchRange = Range(match.range, in: body) else { continue }
            let link = trimLink(String(body[matchRange]))
            guard !link.isEmpty, !own.contains(link), !out.contains(link) else { continue }
            out.append(link)
        }
        return out
    }

    private static func trimLink(_ hit: String) -> String {
        var url = hit
        while let last = url.last {
            if ".,;:!?'\"".contains(last) {
                url.removeLast()
            } else if last == ")" {
                let opens = url.filter { $0 == "(" }.count
                let closes = url.filter { $0 == ")" }.count
                guard closes > opens else { break }
                url.removeLast()
            } else {
                break
            }
        }
        return url
    }
}

private extension ContactAttachmentsViewModel {
    struct Page {
        let items: [ContactAttachmentsItem]
        let before: Int64?
        let hasMore: Bool
    }
}

private extension ContactAttachmentsTab {
    func shows(_ attachment: TackyAttachment) -> Bool {
        switch self {
        case .media: attachment.isImage || attachment.isVideo
        case .files: !attachment.isImage && !attachment.isVideo && !attachment.isAudio
        case .voice: attachment.isAudio
        case .links: false
        }
    }
}

private extension ContactAttachmentsViewModel {
    func startAttachmentEvents() {
        guard eventsTask == nil, let attachmentService else { return }
        eventsTask = Task { [weak self] in
            let events = await attachmentService.events()
            for await event in events {
                guard !Task.isCancelled else { return }
                guard let self, !event.isUpload, event.account == owner else { continue }
                guard items.contains(where: { $0.attachment?.url == event.url }) else { continue }
                states[event.url] = event.state
                objectWillChange.send()
            }
        }
    }

    func loadCounts() async {
        guard let runtime = try? appEnv.xmppRuntime() else { return }
        if let counts = try? await runtime.api.messageMediaCounts(owner.rawValue, chat: chatJID) {
            self.counts = counts
        }
    }

    /// the pictures and videos not here yet, as their bubbles would fetch them
    func autoFetch(_ items: [ContactAttachmentsItem]) {
        guard autoFetches, let attachmentService else { return }
        let owner = owner
        var seen = Set<String>()
        let wanted = items.filter { item in
            guard let attachment = item.attachment, attachment.isImage || attachment.isVideo, !state(of: attachment).isLoaded else { return false }
            return seen.insert("\(item.chat.rawValue):\(item.timestamp)").inserted
        }
        guard !wanted.isEmpty else { return }
        Task {
            for item in wanted {
                await attachmentService.autoFetchIfAllowed(item.message, account: owner, chat: item.chat, isContact: true)
            }
        }
    }

    func refreshStates(for items: [ContactAttachmentsItem]) async {
        guard let attachmentService else { return }
        for item in items {
            guard let attachment = item.attachment else { continue }
            states[attachment.url] = await attachmentService.state(of: attachment, account: owner)
        }
        objectWillChange.send()
    }
}
