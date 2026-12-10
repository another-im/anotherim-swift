import QuickLook
import SwiftfulRouting
import SwiftUI
import UIKit

/// "Media, files and links" of one chat (MEDIA.md §5.1, porting guide A3a):
/// four tabs over `message media`, newest first in month sections, 60 rows
/// a page, with the counts from `message media_counts` on the tabs. What a
/// cell shows comes from `AttachmentService`, as in a bubble.
struct ContactAttachmentsScreen: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.chatPane) private var chatPane
    @Environment(\.openURL) private var openURL
    @StateObject private var viewModel: ContactAttachmentsViewModel
    @State private var viewerURL: URL?

    init(viewModel: ContactAttachmentsViewModel) {
        _viewModel = StateObject(wrappedValue: viewModel)
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker(String(localized: .contactAttachmentsFilter), selection: $viewModel.tab) {
                ForEach(ContactAttachmentsTab.allCases) { tab in
                    Text(tabTitle(tab))
                        .tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            content
        }
        .background(SharedStyle.Colors.Background.light)
        .sharedTopBar(
            title: String(localized: .contactAttachmentsTitle),
            subtitle: viewModel.peerJID.rawValue,
            leading: {
                SharedTopBarButton(
                    image: Image(systemName: "chevron.left"),
                    action: {
                        router.dismissScreen()
                    }
                )
            }
        )
        .task {
            await viewModel.activate()
        }
        .onChange(of: viewModel.tab) { _, _ in
            Task { await viewModel.loadFirstPageIfNeeded() }
        }
        .onDisappear {
            viewModel.stop()
        }
        // a grid scrolled down past its top took the whole card down with it
        .interactiveDismissDisabled()
        // Presented by QuickLook itself, with its Done button and swipe to
        // close (BUG_86: embedded in a sheet it had neither).
        .quickLookPreview($viewerURL)
        .alert(
            .globalError,
            isPresented: Binding(
                get: { viewModel.errorMessage != nil },
                set: { if !$0 { viewModel.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(viewModel.errorMessage ?? "")
        }
    }
}

private extension ContactAttachmentsScreen {
    @ViewBuilder
    var content: some View {
        switch viewModel.tab {
        case .media:
            mediaContent

        case .files, .voice:
            rowsContent

        case .links:
            linksContent
        }
    }

    var mediaContent: some View {
        ScrollView {
            if viewModel.items.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Space.x12, pinnedViews: [.sectionHeaders]) {
                    ForEach(viewModel.sections) { section in
                        SharedSection {
                            LazyVGrid(columns: mediaColumns, spacing: 1) {
                                ForEach(section.items) { item in
                                    if let attachment = item.attachment {
                                        Button {
                                            open(attachment)
                                        } label: {
                                            mediaCell(item, attachment: attachment)
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu {
                                            attachmentMenu(item, attachment)
                                        }
                                    }
                                }
                            }
                        } header: {
                            monthHeader(section)
                        }
                    }
                }
            }

            loadMoreButton
        }
    }

    var rowsContent: some View {
        ScrollView {
            if viewModel.items.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Space.x12, pinnedViews: [.sectionHeaders]) {
                    ForEach(viewModel.sections) { section in
                        SharedSection {
                            ForEach(section.items) { item in
                                if let attachment = item.attachment {
                                    VStack(alignment: .leading, spacing: 4) {
                                        AttachmentBubbleView(
                                            attachment: attachment,
                                            message: item.message,
                                            owner: viewModel.owner,
                                            chat: item.chat
                                        )
                                        Text(rowCaption(item))
                                            .font(SharedStyle.Fonts.caption2)
                                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                                    }
                                    .padding(.horizontal, SharedStyle.Space.x16)
                                    .padding(.vertical, SharedStyle.Space.x8)
                                    Divider()
                                        .padding(.leading, SharedStyle.Space.x16)
                                }
                            }
                        } header: {
                            monthHeader(section)
                        }
                    }
                }
            }

            loadMoreButton
        }
    }

    var linksContent: some View {
        ScrollView {
            if viewModel.items.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Space.x12, pinnedViews: [.sectionHeaders]) {
                    ForEach(viewModel.sections) { section in
                        SharedSection {
                            ForEach(section.items) { item in
                                Button {
                                    // A link a peer sent: only the schemes libtacky
                                    // draws as links open, never tel:, sms: or an app's.
                                    if let url = URL(string: item.link),
                                       let scheme = url.scheme?.lowercased(),
                                       ["http", "https", "mailto", "xmpp", "geo"].contains(scheme) {
                                        openURL(url)
                                    }
                                } label: {
                                    HStack(spacing: SharedStyle.Space.x12) {
                                        Image(systemName: "link")
                                            .font(SharedStyle.Fonts.title3)
                                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                                            .frame(width: 44, height: 44)
                                            .background(
                                                SharedStyle.Colors.Elements.inactive.opacity(0.14),
                                                in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                                            )
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(item.link)
                                                .font(SharedStyle.Fonts.callout)
                                                .foregroundStyle(SharedStyle.Colors.Elements.active)
                                                .lineLimit(2)
                                                .truncationMode(.middle)
                                                .multilineTextAlignment(.leading)
                                            Text(rowCaption(item))
                                                .font(SharedStyle.Fonts.caption2)
                                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                        }
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, SharedStyle.Space.x16)
                                    .padding(.vertical, SharedStyle.Space.x8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(.chatMessageActionsCopy, systemImage: "doc.on.doc") {
                                        UIPasteboard.general.string = item.link
                                    }
                                    showInChatButton(item)
                                }
                                Divider()
                                    .padding(.leading, SharedStyle.Space.x16)
                            }
                        } header: {
                            monthHeader(section)
                        }
                    }
                }
            }

            loadMoreButton
        }
    }

    func monthHeader(_ section: ContactAttachmentsSection) -> some View {
        Text(monthTitle(section.month))
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .textCase(.uppercase)
            .padding(.horizontal, SharedStyle.Space.x16)
            .padding(.vertical, SharedStyle.Space.x8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(SharedStyle.Colors.Background.light)
    }

    var emptyState: some View {
        ContentUnavailableView(
            String(localized: .contactAttachmentsEmpty),
            systemImage: emptyIcon
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    var emptyIcon: String {
        switch viewModel.tab {
        case .media: "photo.on.rectangle.angled"
        case .files: "folder"
        case .voice: "waveform"
        case .links: "link"
        }
    }

    @ViewBuilder
    var loadMoreButton: some View {
        if viewModel.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding()
        } else if viewModel.hasMore, !viewModel.items.isEmpty {
            Button(String(localized: .contactAttachmentsLoadOlder)) {
                Task {
                    await viewModel.loadMore()
                }
            }
            .frame(maxWidth: .infinity)
            .padding()
        }
    }

    var mediaColumns: [GridItem] {
        Array(repeating: GridItem(.flexible(minimum: 0), spacing: 1), count: 3)
    }

    func mediaCell(_ item: ContactAttachmentsItem, attachment: TackyAttachment) -> some View {
        let state = viewModel.state(of: attachment)
        return SharedStyle.Colors.Shape.separator
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                ZStack {
                    ContactAttachmentsThumbnail(attachment: attachment, state: state)

                    switch state {
                    case .loading(let fraction):
                        AttachmentProgressRing(fraction: fraction, size: 32, lineWidth: 3)

                    case .notLoaded:
                        Image(systemName: "arrow.down.circle.fill")
                            .font(SharedStyle.Fonts.title2)
                            .foregroundStyle(.white)
                            .shadow(radius: 2)

                    case .failed:
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(SharedStyle.Fonts.title2)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                            .shadow(radius: 2)

                    case .loaded:
                        if attachment.isVideo {
                            ZStack(alignment: .bottomTrailing) {
                                Color.clear
                                Image(systemName: "play.fill")
                                    .font(SharedStyle.Fonts.title3)
                                    .foregroundStyle(.white)
                                    .shadow(radius: 2)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                if attachment.durationMilliseconds > 0 {
                                    Text(AttachmentFormatting.duration(milliseconds: attachment.durationMilliseconds))
                                        .font(SharedStyle.Fonts.caption2)
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 2)
                                        .background(.black.opacity(0.5), in: Capsule())
                                        .padding(4)
                                }
                            }
                        }
                    }
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }

    @ViewBuilder
    func attachmentMenu(_ item: ContactAttachmentsItem, _ attachment: TackyAttachment) -> some View {
        switch viewModel.state(of: attachment) {
        case .loaded(let fileURL, _):
            Button(.chatAttachmentsOpen, systemImage: "eye") {
                view(attachment, fileURL: fileURL)
            }
            showInChatButton(item)
            Button(role: .destructive) {
                Task { await viewModel.remove(attachment) }
            } label: {
                Label(String(localized: "Chat.Attachments.deleteFromCache", defaultValue: "Delete from cache"), systemImage: "trash")
            }

        case .loading:
            Button(role: .destructive) {
                Task { await viewModel.cancel(attachment) }
            } label: {
                Label(String(localized: "Chat.Attachments.cancelDownload", defaultValue: "Cancel download"), systemImage: "xmark.circle")
            }
            showInChatButton(item)

        case .notLoaded, .failed:
            Button {
                Task { await viewModel.fetch(attachment) }
            } label: {
                Label(String(localized: "Chat.Attachments.download", defaultValue: "Download"), systemImage: "arrow.down.circle")
            }
            showInChatButton(item)
        }
    }

    func open(_ attachment: TackyAttachment) {
        switch viewModel.state(of: attachment) {
        case .loaded(let fileURL, _):
            view(attachment, fileURL: fileURL)

        case .loading:
            Task { await viewModel.cancel(attachment) }

        case .notLoaded, .failed:
            Task { await viewModel.fetch(attachment) }
        }
    }

    func view(_ attachment: TackyAttachment, fileURL: URL) {
        guard PhotoViewerItem.shows(attachment), let item = viewModel.items.first(where: { $0.attachment == attachment }) else {
            viewerURL = fileURL
            return
        }
        PhotoViewerController.present(
            PhotoViewerItem(message: item.message, attachment: attachment),
            showInChat: { showInChat(at: $0) },
            chat: viewModel.chatJID,
            owner: viewModel.owner,
            env: env
        )
    }

    func showInChatButton(_ item: ContactAttachmentsItem) -> some View {
        Button(String(localized: "Gallery.showInChat", defaultValue: "Show in Chat"), systemImage: "bubble.left") {
            showInChat(at: item.message.timestamp)
        }
    }

    /// the chat, out of the card first: the one it was opened over goes to the message,
    /// else it is opened landed on it, as a search hit is
    func showInChat(at timestamp: Int64) {
        let (owner, peer) = (viewModel.owner, viewModel.peerJID)
        if let open = modal?.chat ?? chatPane?.chat, open.owner == owner, open.peer == peer {
            if modal == nil { chatPane?.closeInfo() }
            router.leaveModal(modal) { _ in open.goto(timestamp: timestamp) }
            return
        }
        let isRoom = viewModel.chatJID.hasSuffix(RoomAddress.joinSuffix)
        router.leaveModal(modal) { [env, chatPane] router in
            let chat = ChatViewModel(appEnv: env, owner: owner, peer: peer, isRoom: isRoom)
            chat.landingTimestamp = timestamp
            router.showChat(in: chatPane, chat)
        }
    }

    func rowCaption(_ item: ContactAttachmentsItem) -> String {
        let date = item.date.formatted(date: .abbreviated, time: .shortened)
        let sender = item.message.isOutgoing
            ? String(localized: .chatMessageYou)
            : (item.message.nick.isEmpty ? item.message.fromJID : item.message.nick)
        return sender.isEmpty ? date : "\(sender) · \(date)"
    }

    func tabTitle(_ tab: ContactAttachmentsTab) -> String {
        let title: String = switch tab {
        case .media: String(localized: .contactAttachmentsMedia)
        case .files: String(localized: .contactAttachmentsFiles)
        case .voice: String(localized: "ContactAttachments.voice", defaultValue: "Voice")
        case .links: String(localized: "ContactAttachments.links", defaultValue: "Links")
        }
        guard let count = viewModel.counts[tab.countKey], count > 0 else { return title }
        return "\(title) \(count)"
    }

    func monthTitle(_ month: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(month, equalTo: Date.now, toGranularity: .month) {
            return String(localized: "This Month")
        }
        if let previousMonth = calendar.date(byAdding: .month, value: -1, to: Date.now),
           calendar.isDate(month, equalTo: previousMonth, toGranularity: .month)
        {
            return String(localized: "Last Month")
        }
        return month.formatted(.dateTime.month(.wide).year())
    }
}

/// A grid cell's picture: the store's preview, else the sender's thumbnail.
private struct ContactAttachmentsThumbnail: View {
    let attachment: TackyAttachment
    let state: AttachmentState

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let thumb = AttachmentThumbCache.thumb(attachment) {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: attachment.isVideo ? "video.fill" : "photo.fill")
                    .font(SharedStyle.Fonts.title)
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
            }
        }
        .task(id: state) {
            guard case .loaded(let fileURL, let previewURL) = state else {
                image = nil
                return
            }
            let source = previewURL ?? (attachment.isVideo ? nil : fileURL)
            guard let source else { return }
            // Someone else's file: never decoded past the cell (`PeerImageDecoder`).
            image = await PeerImageDecoder.image(at: source, maxPixelSize: 320, limit: .picture)
        }
    }
}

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

    private let appEnv: AppEnvironment
    private let attachmentService: AttachmentService?
    private var states: [String: AttachmentState] = [:]
    private var before: Int64?
    private var loadedTab: ContactAttachmentsTab?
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

    func activate() async {
        startAttachmentEvents()
        await loadCounts()
        await loadFirstPageIfNeeded()
    }

    func stop() {
        eventsTask?.cancel()
        eventsTask = nil
    }

    /// The first page of the current tab, unless it is already showing.
    func loadFirstPageIfNeeded() async {
        guard loadedTab != tab else { return }
        loadedTab = tab
        generation += 1
        items = []
        before = nil
        hasMore = true
        await loadMore()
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
            await refreshStates(for: incoming)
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

    func refreshStates(for items: [ContactAttachmentsItem]) async {
        guard let attachmentService else { return }
        for item in items {
            guard let attachment = item.attachment else { continue }
            states[attachment.url] = await attachmentService.state(of: attachment, account: owner)
        }
        objectWillChange.send()
    }
}
