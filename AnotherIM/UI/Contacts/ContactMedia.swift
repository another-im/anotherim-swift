import QuickLook
import SwiftfulRouting
import SwiftUI
import UIKit

/// What a card's media opens over the card: a file in Quick Look, a picture's Share…, the tabs' copy under the bar,
/// an error. Held by the card and presented from its form: a form hands a modifier of the section to each of its rows,
/// and one request presented from several rows at once is closed as soon as it opens.
struct ContactMediaShown {
    var viewerURL: URL?
    /// a picture's Share… from its hold menu
    var share: AttachmentFileItem?
    /// the tabs' copy under the card's bar, drawn over the card's form
    var pinned: ContactMediaPinned?
    /// a load or a download that failed
    var error: String?
}

extension View {
    func contactMediaCovers(_ shown: Binding<ContactMediaShown>) -> some View {
        overlay(alignment: .topLeading) {
            if let pinned = shown.wrappedValue.pinned {
                ContactMediaPinnedTabs(viewModel: pinned.viewModel, place: pinned.place)
            }
        }
        .quickLookPreview(shown.viewerURL)
        .sheet(item: shown.share) { item in
            KitActivitySheet(items: [item.url])
        }
        .alert(String(localized: .globalError), isPresented: Binding(get: { shown.wrappedValue.error != nil }, set: { if !$0 { shown.wrappedValue.error = nil } })) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(shown.wrappedValue.error ?? "")
        }
    }
}

/// A chat's media at the foot of a contact's or a group's card (style guide 4в14): the tabs Media, Files, Voice and
/// Links with their counts, then the tab's months, newest first: the pictures in a grid of three, the files and voice
/// notes as they are drawn in a bubble, the links as rows. The next page comes by itself at the foot. A chat with
/// nothing has no tabs.
struct ContactMediaSection: View {
    @StateObject private var viewModel: ContactAttachmentsViewModel
    @StateObject private var swipe = KitPageOffset()
    @StateObject private var place = ContactMediaPlace()
    @StateObject private var pager = ContactMediaPager()
    @Binding private var shown: ContactMediaShown
    private let autoFetches: Bool

    /// `chatJID`: a group's chat, where it is not the peer's address; `autoFetches`: a contact's, whose media load
    /// by themselves
    init(env: AppEnvironment, owner: BareJID, peer: BareJID, chatJID: String? = nil, autoFetches: Bool = false, shown: Binding<ContactMediaShown>) {
        self.init(viewModel: ContactAttachmentsViewModel(appEnv: env, owner: owner, peerJID: peer, chatJID: chatJID), autoFetches: autoFetches, shown: shown)
    }

    init(viewModel: @escaping @autoclosure () -> ContactAttachmentsViewModel, autoFetches: Bool = false, shown: Binding<ContactMediaShown>) {
        _viewModel = StateObject(wrappedValue: viewModel())
        self.autoFetches = autoFetches
        _shown = shown
    }

    var body: some View {
        Group {
            if viewModel.counts.values.contains(where: { $0 > 0 }) || !viewModel.items.isEmpty {
                Section {
                    ContactMediaTabs(viewModel: viewModel)
                        .background(ContactMediaPlaceProbe(place: place))
                        .listRowInsets(EdgeInsets())
                }
                ContactMediaRows(viewModel: viewModel, swipe: swipe, viewerURL: $shown.viewerURL, share: $shown.share)
            } else {
                // a form drops an empty group and its task with it: a clear line carries the task until counts come
                Color.clear
                    .frame(height: 0)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityHidden(true)
            }
        }
        // each row runs these; the model stops with the card (its deinit), not with a row scrolled away
        .task { await viewModel.activate() }
        .onAppear {
            pager.viewModel = viewModel
            pager.offset = swipe
            pager.place = place
            place.connect(pager)
            if shown.pinned?.place !== place {
                shown.pinned = ContactMediaPinned(viewModel: viewModel, place: place)
            }
        }
        .onChange(of: autoFetches, initial: true) { _, on in viewModel.autoFetches = on }
        .onChange(of: viewModel.tab) { _, _ in
            place.tabChanging()
            Task { await viewModel.loadFirstPageIfNeeded() }
        }
        .onChange(of: viewModel.errorMessage) { _, message in
            guard let message else { return }
            shown.error = message
            viewModel.errorMessage = nil
        }
    }
}

/// The four tabs as the kit's segments, a tab's count after its name.
struct ContactMediaTabs: View {
    @ObservedObject var viewModel: ContactAttachmentsViewModel

    var body: some View {
        KitSegments(items: ContactAttachmentsTab.allCases.map { (id: $0, title: title($0)) }, selection: $viewModel.tab)
            .padding(.horizontal, SharedStyle.Space.x8)
            .accessibilityLabel(String(localized: .contactAttachmentsFilter))
    }

    private func title(_ tab: ContactAttachmentsTab) -> String {
        let title: String = switch tab {
        case .media: String(localized: .contactAttachmentsMedia)
        case .files: String(localized: .contactAttachmentsFiles)
        case .voice: String(localized: "ContactAttachments.voice", defaultValue: "Voice")
        case .links: String(localized: "ContactAttachments.links", defaultValue: "Links")
        }
        guard let count = viewModel.counts[tab.countKey], count > 0 else { return title }
        return "\(title) \(count)"
    }
}

/// The open tab's months as a form's sections, and the next page asked for once the foot shows.
struct ContactMediaRows: View {
    @EnvironmentObject private var env: AppEnvironment
    @ObservedObject var viewModel: ContactAttachmentsViewModel
    let swipe: KitPageOffset
    @Binding var viewerURL: URL?
    @Binding var share: AttachmentFileItem?
    @Environment(\.openURL) private var openURL
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.chatPane) private var chatPane

    var body: some View {
        if viewModel.items.isEmpty, !viewModel.isLoading {
            Section {
                KitEmptyState(title: String(localized: .contactAttachmentsEmpty), systemImage: emptyIcon)
                    .contactMediaShift(swipe)
                    .listRowBackground(Color.clear)
            }
        }
        ForEach(viewModel.sections) { section in
            KitSection(title: monthTitle(section.month)) {
                switch viewModel.tab {
                case .media:
                    grid(section.items)
                        .contactMediaShift(swipe)
                        .listRowInsets(EdgeInsets())

                case .files, .voice:
                    ForEach(section.items) { fileRow($0).contactMediaShift(swipe) }

                case .links:
                    ForEach(section.items) { linkRow($0).contactMediaShift(swipe) }
                }
            }
        }
        if viewModel.isLoading || (viewModel.hasMore && !viewModel.items.isEmpty) {
            Section {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .onAppear {
                        guard !viewModel.isLoading else { return }
                        Task { await viewModel.loadMore() }
                    }
            }
        }
    }

    private var emptyIcon: String {
        switch viewModel.tab {
        case .media: "photo.on.rectangle.angled"
        case .files: "folder"
        case .voice: "waveform"
        case .links: "link"
        }
    }

    private func grid(_ items: [ContactAttachmentsItem]) -> some View {
        ContactMediaGrid {
            ForEach(items) { item in
                if let attachment = item.attachment {
                    // a tap of its own, not a button: in a form's row a button acts on release even after the hold
                    // that opened its menu
                    mediaCell(attachment)
                        .onTapGesture { open(attachment, of: item.message) }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityAction { open(attachment, of: item.message) }
                        .accessibilityLabel(attachment.isVideo
                            ? String(localized: "ContactAttachments.video", defaultValue: "Video, \(rowCaption(item))")
                            : String(localized: "ContactAttachments.photo", defaultValue: "Photo, \(rowCaption(item))"))
                        .kitHoldMenu { attachmentMenu(item, attachment) }
                }
            }
        }
    }

    private func mediaCell(_ attachment: TackyAttachment) -> some View {
        let state = viewModel.state(of: attachment)
        return Color(.tertiarySystemFill)
            .overlay {
                ZStack {
                    ContactMediaThumbnail(attachment: attachment, state: state)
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
                            videoMarks(attachment)
                        }
                    }
                }
            }
            .clipped()
            .contentShape(Rectangle())
    }

    private func videoMarks(_ attachment: TackyAttachment) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Image(systemName: "play.fill")
                .font(SharedStyle.Fonts.title3)
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if attachment.durationMilliseconds > 0 {
                Text(AttachmentFormatting.duration(milliseconds: attachment.durationMilliseconds))
                    .font(SharedStyle.Fonts.caption2)
                    .foregroundStyle(.white)
                    .padding(SharedStyle.Label.badge)
                    .background(.black.opacity(0.5), in: Capsule())
                    .padding(SharedStyle.Space.x4)
            }
        }
    }

    @ViewBuilder
    private func fileRow(_ item: ContactAttachmentsItem) -> some View {
        if let attachment = item.attachment {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                AttachmentBubbleView(attachment: attachment, message: item.message, owner: viewModel.owner, chat: item.chat)
                Text(rowCaption(item))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            .padding(.vertical, SharedStyle.Space.x4)
        }
    }

    private func linkRow(_ item: ContactAttachmentsItem) -> some View {
        Button {
            // a link a peer sent: only the schemes libtacky draws as links open, never tel:, sms: or an app's
            if let url = URL(string: item.link), let scheme = url.scheme?.lowercased(), ["http", "https", "mailto", "xmpp", "geo"].contains(scheme) {
                openURL(url)
            }
        } label: {
            KitRow(title: item.link, subtitle: rowCaption(item), titleColor: SharedStyle.Colors.Elements.active, leading: {
                KitIconTile(systemImage: "link", tint: Color(.systemTeal))
            }, trailing: { EmptyView() })
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .kitHoldMenu {
            [
                .item(KitMenuItem(id: "copy", title: String(localized: .chatMessageActionsCopy), systemImage: "doc.on.doc") {
                    UIPasteboard.general.string = item.link
                }),
                .item(showInChatItem(item))
            ]
        }
    }

    private func showInChatItem(_ item: ContactAttachmentsItem) -> KitMenuItem {
        KitMenuItem(id: "showInChat", title: String(localized: "Gallery.showInChat", defaultValue: "Show in Chat"), systemImage: "bubble.left") {
            showInChat(at: item.message.timestamp)
        }
    }

    /// a picture's or a video's hold menu: Show in Chat, then what the bubble's menu has for a file
    private func attachmentMenu(_ item: ContactAttachmentsItem, _ attachment: TackyAttachment) -> [KitMenuEntry] {
        var items = [showInChatItem(item)]
        switch viewModel.state(of: attachment) {
        case .loaded(let fileURL, _):
            items += [
                KitMenuItem(id: "open", title: String(localized: .chatAttachmentsOpen), systemImage: "eye") {
                    open(attachment, of: item.message)
                },
                KitMenuItem(id: "save", title: String(localized: .globalSave), systemImage: ChatAttachmentActions.saveGlyph) {
                    save(fileURL, attachment)
                },
                KitMenuItem(id: "share", title: String(localized: .chatAttachmentsShare), systemImage: "square.and.arrow.up") {
                    share = AttachmentFileItem(url: fileURL)
                },
                KitMenuItem(
                    id: "remove",
                    title: String(localized: "Chat.Attachments.deleteFromCache", defaultValue: "Delete from cache"),
                    systemImage: "trash",
                    role: .destructive
                ) {
                    Task { await viewModel.remove(attachment) }
                }
            ]

        case .loading:
            items.append(KitMenuItem(
                id: "cancel",
                title: String(localized: "Chat.Attachments.cancelDownload", defaultValue: "Cancel download"),
                systemImage: "xmark.circle",
                role: .destructive
            ) {
                Task { await viewModel.cancel(attachment) }
            })

        case .notLoaded, .failed:
            items.append(KitMenuItem(id: "fetch", title: String(localized: "Chat.Attachments.download", defaultValue: "Download"), systemImage: "arrow.down.circle") {
                Task { await viewModel.fetch(attachment) }
            })
        }
        return items.map { .item($0) }
    }

    /// Photos on the phone, a folder on the mac (`AttachmentSaver`)
    private func save(_ fileURL: URL, _ attachment: TackyAttachment) {
        Task {
            do {
                guard let saved = try await AttachmentSaver.save(fileURL, name: attachment.name, isVideo: attachment.isVideo) else { return }
                router.showStatusToast(.normal(iconName: "checkmark.circle", title: saved))
            } catch {
                viewModel.errorMessage = error.localizedDescription
            }
        }
    }

    private func open(_ attachment: TackyAttachment, of message: TackyMessage) {
        switch viewModel.state(of: attachment) {
        case .loaded(let fileURL, _):
            guard PhotoViewerItem.shows(attachment) else {
                viewerURL = fileURL
                return
            }
            PhotoViewerController.present(
                PhotoViewerItem(message: message, attachment: attachment),
                showInChat: { showInChat(at: $0) },
                chat: viewModel.chatJID,
                owner: viewModel.owner,
                env: env,
                isContact: viewModel.autoFetches
            )

        case .loading:
            Task { await viewModel.cancel(attachment) }

        case .notLoaded, .failed:
            Task { await viewModel.fetch(attachment) }
        }
    }

    /// the chat, out of the card first: the one it was opened over goes to the message,
    /// else it is opened landed on it, as a search hit is
    private func showInChat(at timestamp: Int64) {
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

    private func rowCaption(_ item: ContactAttachmentsItem) -> String {
        let date = item.date.formatted(date: .abbreviated, time: .shortened)
        let sender = item.message.isOutgoing
            ? String(localized: .chatMessageYou)
            : (item.message.nick.isEmpty ? item.message.fromJID : item.message.nick)
        return sender.isEmpty ? date : "\(sender) · \(date)"
    }

    private func monthTitle(_ month: Date) -> String {
        let calendar = Calendar.autoupdatingCurrent
        if calendar.isDate(month, equalTo: Date.now, toGranularity: .month) {
            return String(localized: "This Month")
        }
        if let previous = calendar.date(byAdding: .month, value: -1, to: Date.now), calendar.isDate(month, equalTo: previous, toGranularity: .month) {
            return String(localized: "Last Month")
        }
        return month.formatted(.dateTime.month(.wide).year())
    }
}

/// a month's pictures three to a row, each row whole points high: square cells a fraction of a point high made the
/// row a point higher or lower by where the list put it, and iOS 26 laid it out again until UIKit stopped the app
struct ContactMediaGrid: Layout {
    static let columns = 3
    static let spacing: CGFloat = 1

    /// a cell's width: the row's width shared by the columns
    static func cellWidth(_ width: CGFloat) -> CGFloat {
        max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// a row's height: the cell's width, cut to whole points
    static func rowHeight(_ width: CGFloat) -> CGFloat {
        cellWidth(width).rounded(.down)
    }

    static func height(count: Int, width: CGFloat) -> CGFloat {
        let rows = (count + columns - 1) / columns
        guard rows > 0 else { return 0 }
        return CGFloat(rows) * rowHeight(width) + CGFloat(rows - 1) * spacing
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout Void) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0
        return CGSize(width: width, height: Self.height(count: subviews.count, width: width))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        let (width, height) = (Self.cellWidth(bounds.width), Self.rowHeight(bounds.width))
        for (index, subview) in subviews.enumerated() {
            let origin = CGPoint(
                x: bounds.minX + CGFloat(index % Self.columns) * (width + Self.spacing),
                y: bounds.minY + CGFloat(index / Self.columns) * (height + Self.spacing)
            )
            subview.place(at: origin, proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

/// A grid cell's picture: the store's preview, else the sender's thumbnail, never decoded past the cell.
private struct ContactMediaThumbnail: View {
    let attachment: TackyAttachment
    let state: AttachmentState

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let picture = image ?? AttachmentThumbCache.thumb(attachment) {
                Image(uiImage: picture)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Image(systemName: attachment.isVideo ? "video" : "photo")
                    .font(SharedStyle.Fonts.title2)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .task(id: state) {
            guard case .loaded(let fileURL, let previewURL) = state else {
                image = nil
                return
            }
            guard let source = previewURL ?? (attachment.isVideo ? nil : fileURL) else { return }
            image = await PeerImageDecoder.image(at: source, maxPixelSize: 320, limit: .picture)
        }
    }
}
