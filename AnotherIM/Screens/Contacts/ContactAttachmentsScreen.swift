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
    /// the tabs side by side, swiped through as well as picked; a swipe right on the first one is back
    var content: some View {
        TabView(selection: $viewModel.tab) {
            ForEach(ContactAttachmentsTab.allCases) { tab in
                page(tab)
                    .tag(tab)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    @ViewBuilder
    func page(_ tab: ContactAttachmentsTab) -> some View {
        switch tab {
        case .media:
            mediaContent(tab)

        case .files, .voice:
            rowsContent(tab)

        case .links:
            linksContent(tab)
        }
    }

    func mediaContent(_ tab: ContactAttachmentsTab) -> some View {
        ScrollView {
            if viewModel.items(of: tab).isEmpty {
                emptyState(tab)
            } else {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Space.x12, pinnedViews: [.sectionHeaders]) {
                    ForEach(viewModel.sections(of: tab)) { section in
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

            loadMoreButton(tab)
        }
    }

    func rowsContent(_ tab: ContactAttachmentsTab) -> some View {
        ScrollView {
            if viewModel.items(of: tab).isEmpty {
                emptyState(tab)
            } else {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Space.x12, pinnedViews: [.sectionHeaders]) {
                    ForEach(viewModel.sections(of: tab)) { section in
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

            loadMoreButton(tab)
        }
    }

    func linksContent(_ tab: ContactAttachmentsTab) -> some View {
        ScrollView {
            if viewModel.items(of: tab).isEmpty {
                emptyState(tab)
            } else {
                LazyVStack(alignment: .leading, spacing: SharedStyle.Space.x12, pinnedViews: [.sectionHeaders]) {
                    ForEach(viewModel.sections(of: tab)) { section in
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

            loadMoreButton(tab)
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

    func emptyState(_ tab: ContactAttachmentsTab) -> some View {
        ContentUnavailableView(
            String(localized: .contactAttachmentsEmpty),
            systemImage: emptyIcon(tab)
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    func emptyIcon(_ tab: ContactAttachmentsTab) -> String {
        switch tab {
        case .media: "photo.on.rectangle.angled"
        case .files: "folder"
        case .voice: "waveform"
        case .links: "link"
        }
    }

    @ViewBuilder
    func loadMoreButton(_ tab: ContactAttachmentsTab) -> some View {
        if viewModel.loading.contains(tab) {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding()
        } else if viewModel.hasMore(tab), !viewModel.items(of: tab).isEmpty {
            Button(String(localized: .contactAttachmentsLoadOlder)) {
                Task {
                    await viewModel.loadMore(tab)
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
struct ContactAttachmentsPage: Equatable, Sendable {
    var items: [ContactAttachmentsItem] = []
    var before: Int64?
    var hasMore = true
}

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
