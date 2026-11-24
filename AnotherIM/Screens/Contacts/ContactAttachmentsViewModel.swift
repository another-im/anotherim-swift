import SwiftUI

@MainActor
final class ContactAttachmentsViewModel: ObservableObject {
    static let pageSize = 60

    @Published var tab: ContactAttachmentsTab = .media
    /// each tab's rows, kept while the page is open, so a swipe shows the next tab's at once
    @Published private(set) var pages: [ContactAttachmentsTab: ContactAttachmentsPage] = [:]
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var loading: Set<ContactAttachmentsTab> = []
    @Published var errorMessage: String?

    let owner: BareJID
    let peerJID: BareJID

    private let appEnv: AppEnvironment
    private let attachmentService: AttachmentService?
    private var states: [String: AttachmentState] = [:]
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

    var items: [ContactAttachmentsItem] { items(of: tab) }

    func items(of tab: ContactAttachmentsTab) -> [ContactAttachmentsItem] {
        pages[tab]?.items ?? []
    }

    func hasMore(_ tab: ContactAttachmentsTab) -> Bool {
        pages[tab]?.hasMore ?? true
    }

    /// Items in month sections, newest month first, keeping the rows' order.
    func sections(of tab: ContactAttachmentsTab) -> [ContactAttachmentsSection] {
        let calendar = Calendar.autoupdatingCurrent
        var out: [ContactAttachmentsSection] = []
        var current: (month: Date, items: [ContactAttachmentsItem])?
        for item in items(of: tab) {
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

    func activate() async {
        startAttachmentEvents()
        await loadCounts()
        await loadFirstPageIfNeeded()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    /// The first page of the current tab and of its neighbours, the ones a swipe shows next.
    func loadFirstPageIfNeeded() async {
        let all = ContactAttachmentsTab.allCases
        guard let index = all.firstIndex(of: tab) else { return }
        for near in [index, index + 1, index - 1] where all.indices.contains(near) {
            await loadFirstPage(of: all[near])
        }
    }

    private func loadFirstPage(of tab: ContactAttachmentsTab) async {
        guard pages[tab] == nil else { return }
        pages[tab] = ContactAttachmentsPage()
        await loadMore(tab)
    }

    func loadMore(_ tab: ContactAttachmentsTab) async {
        guard !loading.contains(tab), let page = pages[tab], page.hasMore else { return }
        loading.insert(tab)
        defer { loading.remove(tab) }
        do {
            let runtime = try appEnv.xmppRuntime()
            let rows = try await runtime.api.messageMedia(
                owner.rawValue,
                chat: chatJID,
                kind: tab.queryKind,
                limit: Self.pageSize,
                before: page.before
            )
            let existing = Set(page.items.map(\.id))
            let incoming = Self.items(of: rows, tab: tab, chat: peerJID).filter { !existing.contains($0.id) }
            pages[tab] = ContactAttachmentsPage(
                items: page.items + incoming,
                before: rows.last?.timestamp,
                hasMore: rows.count >= Self.pageSize
            )
            await refreshStates(for: incoming)
        } catch {
            pages[tab]?.hasMore = false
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
                guard pages.values.contains(where: { $0.items.contains { $0.attachment?.url == event.url } }) else { continue }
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

    func refreshStates(for items: [ContactAttachmentsItem]) async {
        guard let attachmentService else { return }
        for item in items {
            guard let attachment = item.attachment else { continue }
            states[attachment.url] = await attachmentService.state(of: attachment, account: owner)
        }
        objectWillChange.send()
    }
}
