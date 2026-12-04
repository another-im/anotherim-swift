import SwiftUI

@MainActor
final class ContactAttachmentsViewModel: ObservableObject {
    static let pageSize = 60

    @Published var tab: ContactAttachmentsTab = .media {
        willSet { holdsStrip = newValue != tab && isAtStrip }
    }
    /// each tab's rows, kept while the card is open, so a swipe shows the next tab's at once
    @Published private(set) var pages: [ContactAttachmentsTab: ContactAttachmentsPage] = [:] {
        didSet { rowCache = [:] }
    }
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var loading: Set<ContactAttachmentsTab> = []
    @Published var errorMessage: String?
    /// a file QuickLook shows over the card
    @Published var viewerURL: URL?
    /// the tabs have scrolled under the card's bar: a copy of them stays there
    @Published private(set) var isStripPinned = false
    /// the tabs' place across the card and their size, for the pinned copy
    @Published private(set) var stripFrame: CGRect = .zero
    /// what a short tab is padded with under its rows, so the tabs can still reach the bar, as telegram's panes do
    @Published private(set) var filler: CGFloat = 0

    /// the rows' sideways travel under a finger, kept apart so a drag redraws the rows alone
    let swipe = ContactAttachmentsSwipe()
    private var rowCache: [ContactAttachmentsTab: [ContactAttachmentsRow]] = [:]
    private var isActive = false
    /// the tabs' place in the scrolled content, kept once they leave the screen
    private var stripContentY: CGFloat?
    /// a view inside the tabs' row: the list tells a row's place only through UIKit once it is laid out
    weak var probe: UIView? {
        didSet { measure() }
    }
    private weak var scrollView: UIScrollView?
    /// another tab was picked with the tabs at the bar: they stay there under the new rows
    private var holdsStrip = false
    private var settleTask: Task<Void, Never>?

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

    /// whether the chat has anything to show: a card of a chat with none has no tabs at all
    var hasAny: Bool {
        counts.values.contains { $0 > 0 }
    }

    /// the counts, as the card opens: they say whether to draw the tabs
    func prepare() async {
        await loadCounts()
    }

    /// the tabs came on screen: the first pages, and the downloads' progress from here on
    func activate() async {
        guard !isActive else { return }
        isActive = true
        startAttachmentEvents()
        await loadFirstPageIfNeeded()
    }

    /// the rows a tab draws in the card's list: months, the pictures three to a row, a row a file or a link
    func rows(of tab: ContactAttachmentsTab) -> [ContactAttachmentsRow] {
        if let cached = rowCache[tab] { return cached }
        var out: [ContactAttachmentsRow] = []
        for section in sections(of: tab) {
            out.append(.month(section.month))
            if tab == .media {
                for start in stride(from: 0, to: section.items.count, by: ContactAttachmentsRow.columns) {
                    out.append(.media(Array(section.items[start ..< min(start + ContactAttachmentsRow.columns, section.items.count)])))
                }
            } else {
                out.append(contentsOf: section.items.map(ContactAttachmentsRow.item))
            }
        }
        rowCache[tab] = out
        return out
    }

    // MARK: - The tabs' place

    /// the room over and under the tabs in their row and in the pinned copy
    static let stripPadding = SharedStyle.Space.x8

    /// where the tabs are now, read from the list itself: whether they have reached the bar, and how much
    /// to pad a short tab with so the scroll stops with them there, as telegram's panes do.
    /// asked on every scroll and whenever the tabs' row is laid out
    func measure() {
        measureNow()
        // the list moves its rows after it has told of a change: once more when it has settled
        settleTask?.cancel()
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.measureNow()
        }
    }

    private func measureNow() {
        if let probe, probe.window != nil {
            if scrollView == nil {
                scrollView = sequence(first: probe.superview, next: { $0?.superview }).compactMap { $0 as? UIScrollView }.first
            }
            if let scrollView {
                let frame = probe.convert(probe.bounds, to: scrollView)
                stripContentY = frame.minY - Self.stripPadding
                let place = CGRect(x: frame.minX, y: 0, width: frame.width, height: frame.height)
                if stripFrame != place {
                    stripFrame = place
                }
            }
        }
        guard let scrollView, let stripContentY else { return }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let pinned = top >= stripContentY
        if pinned != isStripPinned {
            isStripPinned = pinned
        }
        let end = scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom
        let target = stripContentY - scrollView.adjustedContentInset.top
        let wanted = max(0, filler + target - end)
        if abs(wanted - filler) > 0.5 {
            filler = wanted
        } else if holdsStrip, end >= target - 1 {
            holdsStrip = false
            if abs(scrollView.contentOffset.y - target) > 0.5 {
                scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: target), animated: false)
            }
        }
    }

    /// the tabs are at the bar, or within the gap over their card of it
    private var isAtStrip: Bool {
        guard let scrollView, let stripContentY else { return false }
        return scrollView.contentOffset.y + scrollView.adjustedContentInset.top >= stripContentY - SharedStyle.Space.x16
    }

    /// the window's y under which the media are: the bar's foot once the tabs are pinned, else their own top
    var paneTop: CGFloat {
        guard let scrollView, let stripContentY else { return .greatestFiniteMagnitude }
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        return scrollView.convert(CGPoint(x: 0, y: max(top, stripContentY)), to: nil).y
    }

    // MARK: - Pages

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
        } catch is CancellationError {
            // the row that asked went off screen; the next one to show asks again
            return
        } catch {
            pages[tab]?.hasMore = false
            errorMessage = ErrorText.message(error)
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

/// the media rows' sideways travel while a finger swipes to the next tab
@MainActor
final class ContactAttachmentsSwipe: ObservableObject {
    @Published var offset: CGFloat = 0
}
