import QuickLook
import SwiftfulRouting
import SwiftUI
import UIKit

/// "Media, files and links" of one chat at the foot of its card (MEDIA.md §5.1, porting guide A3a), as
/// telegram's profile has its panes: four tabs over `message media`, newest first under their months, 60 rows
/// a page, the counts from `message media_counts` on the tabs. the rows are the card's own list rows, so one
/// scroll carries the card and the media and only what is on screen is drawn; the tabs stay under the card's
/// bar once they reach it (`contactAttachments`), and a swipe sideways under them goes to the next tab.
/// a chat with nothing to show has no tabs. what a cell shows comes from `AttachmentService`, as in a bubble
struct ContactAttachmentsPane: View {
    @ObservedObject var model: ContactAttachmentsViewModel

    var body: some View {
        if model.hasAny {
            let rows = model.rows(of: model.tab)
            SharedSection {
                ContactAttachmentsStrip(model: model)
                    .listRowInsets(ContactAttachmentsStrip.insets)
                    .listRowSeparator(.hidden)
                    .background(ContactAttachmentsProbe(model: model))
                    .task { await model.activate() }
                ForEach(rows) { row in
                    ContactAttachmentsRowView(model: model, row: row)
                }
                foot(rows)
            }
            // a short tab still lets the tabs reach the bar
            Section {
                Color.clear
                    .frame(height: model.filler)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
    }

    @ViewBuilder
    private func foot(_ rows: [ContactAttachmentsRow]) -> some View {
        let tab = model.tab
        if model.hasMore(tab) || model.loading.contains(tab) {
            // older rows are read as the list's end comes on screen
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, SharedStyle.Space.x8)
                .listRowSeparator(.hidden)
                .task(id: rows.count) { await model.loadMore(tab) }
        } else if rows.isEmpty {
            ContentUnavailableView(String(localized: .contactAttachmentsEmpty), systemImage: tab.emptyIcon)
                .frame(maxWidth: .infinity)
                .frame(height: Self.emptyHeight)
                .listRowSeparator(.hidden)
        }
    }

    private static let emptyHeight: CGFloat = 220
}

extension View {
    /// a card whose list ends in `ContactAttachmentsPane`: the tabs pinned under its bar once they scroll there,
    /// the swipe between them, and what the media open over the card
    func contactAttachments(_ model: ContactAttachmentsViewModel?) -> some View {
        modifier(ContactAttachmentsCard(model: model))
    }
}

private struct ContactAttachmentsCard: ViewModifier {
    let model: ContactAttachmentsViewModel?

    func body(content: Content) -> some View {
        content
            // every scroll and every change of the content's size
            .onScrollGeometryChange(for: CGPoint.self) { geometry in
                CGPoint(x: geometry.contentSize.height, y: geometry.contentOffset.y)
            } action: { _, _ in
                model?.measure()
            }
            .overlay(alignment: .top) {
                if let model {
                    ContactAttachmentsPinnedStrip(model: model)
                }
            }
            .gesture(SharedPagingPan(isEnabled: model != nil, begins: begins, onChanged: changed, onEnded: ended))
    }

    private var index: Int? {
        model.flatMap { ContactAttachmentsTab.allCases.firstIndex(of: $0.tab) }
    }

    /// under the tabs only, and only toward a tab that is there: a swipe right on the first one is left to "back"
    private func begins(_ start: CGPoint, _ view: UIView, _ leftwards: Bool) -> Bool {
        guard let model, model.hasAny, let index, view.convert(start, to: nil).y >= model.paneTop else { return false }
        return ContactAttachmentsTab.allCases.indices.contains(index + (leftwards ? 1 : -1))
    }

    private func changed(_ translation: CGFloat) {
        guard let model, let index else { return }
        let last = ContactAttachmentsTab.allCases.count - 1
        let beyond = (translation > 0 && index == 0) || (translation < 0 && index == last)
        model.swipe.offset = beyond ? translation / 3 : translation
    }

    private func ended(_ translation: CGFloat, _ velocity: CGFloat) {
        guard let model, let index else { return }
        let width = model.stripFrame.width
        let step = translation < 0 ? 1 : -1
        let target = index + step
        let far = abs(translation) > width / 4 || (abs(velocity) > 500 && (velocity < 0) == (step > 0))
        guard far, width > 0, ContactAttachmentsTab.allCases.indices.contains(target) else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { model.swipe.offset = 0 }
            return
        }
        withAnimation(.easeIn(duration: 0.12)) {
            model.swipe.offset = CGFloat(-step) * width
        } completion: {
            model.tab = ContactAttachmentsTab.allCases[target]
            model.swipe.offset = CGFloat(step) * width
            withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { model.swipe.offset = 0 }
        }
    }
}

/// the tabs' copy under the card's bar while their own row is scrolled past it, and what the media open
private struct ContactAttachmentsPinnedStrip: View {
    @ObservedObject var model: ContactAttachmentsViewModel

    var body: some View {
        VStack(spacing: 0) {
            if model.isStripPinned {
                ContactAttachmentsStrip(model: model)
                    .frame(width: model.stripFrame.width)
                    .padding(.vertical, ContactAttachmentsViewModel.stripPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, model.stripFrame.minX)
                    .background(SharedStyle.Colors.Background.light)
                Divider()
            }
        }
        .onChange(of: model.tab) { _, _ in
            Task { await model.loadFirstPageIfNeeded() }
        }
        // Presented by QuickLook itself, with its Done button and swipe to
        // close (BUG_86: embedded in a sheet it had neither).
        .quickLookPreview($model.viewerURL)
        .alert(
            .globalError,
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            )
        ) {
            Button(.globalOk, role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
    }
}

/// the tabs with their counts
private struct ContactAttachmentsStrip: View {
    static let insets = EdgeInsets(
        top: ContactAttachmentsViewModel.stripPadding,
        leading: SharedStyle.Space.x12,
        bottom: ContactAttachmentsViewModel.stripPadding,
        trailing: SharedStyle.Space.x12
    )

    @ObservedObject var model: ContactAttachmentsViewModel

    var body: some View {
        Picker(String(localized: .contactAttachmentsFilter), selection: $model.tab) {
            ForEach(ContactAttachmentsTab.allCases) { tab in
                Text(title(tab))
                    .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
    }

    private func title(_ tab: ContactAttachmentsTab) -> String {
        let title: String = switch tab {
        case .media: String(localized: .contactAttachmentsMedia)
        case .files: String(localized: .contactAttachmentsFiles)
        case .voice: String(localized: "ContactAttachments.voice", defaultValue: "Voice")
        case .links: String(localized: "ContactAttachments.links", defaultValue: "Links")
        }
        guard let count = model.counts[tab.countKey], count > 0 else { return title }
        return "\(title) \(count)"
    }
}

/// a view in the tabs' row that says where the row is: a list row's place moves with no word to SwiftUI
private struct ContactAttachmentsProbe: UIViewRepresentable {
    final class Probe: UIView {
        var onLayout: () -> Void = {}

        override func layoutSubviews() {
            super.layoutSubviews()
            onLayout()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            onLayout()
        }
    }

    let model: ContactAttachmentsViewModel

    func makeUIView(context _: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        // after the pass that laid it out: the measure publishes
        view.onLayout = { [weak model, weak view] in
            DispatchQueue.main.async {
                guard let model, let view else { return }
                if model.probe === view { model.measure() } else { model.probe = view }
            }
        }
        return view
    }

    func updateUIView(_: Probe, context _: Context) {}
}

/// a media row follows the finger that swipes to the next tab, inside its own bounds
private struct ContactAttachmentsShift: ViewModifier {
    @ObservedObject var swipe: ContactAttachmentsSwipe

    func body(content: Content) -> some View {
        content
            .offset(x: swipe.offset)
            .frame(maxWidth: .infinity)
            .clipped()
    }
}

/// one row of the card's list: a month, three pictures, a file or a link
private struct ContactAttachmentsRowView: View {
    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.router) private var router
    @Environment(\.sharedModal) private var modal
    @Environment(\.chatPane) private var chatPane
    @Environment(\.openURL) private var openURL
    @ObservedObject var model: ContactAttachmentsViewModel
    let row: ContactAttachmentsRow

    var body: some View {
        switch row {
        case .month(let month):
            Text(Self.monthTitle(month))
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .textCase(.uppercase)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .modifier(ContactAttachmentsShift(swipe: model.swipe))
                .listRowInsets(EdgeInsets(top: 0, leading: SharedStyle.Space.x16, bottom: SharedStyle.Space.x6, trailing: SharedStyle.Space.x16))
                .listRowSeparator(.hidden)

        case .media(let items):
            HStack(spacing: 1) {
                ForEach(items) { item in
                    if let attachment = item.attachment {
                        Button {
                            open(attachment)
                        } label: {
                            mediaCell(attachment)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            attachmentMenu(item, attachment)
                        }
                    }
                }
                ForEach(items.count ..< ContactAttachmentsRow.columns, id: \.self) { _ in
                    Color.clear
                        .aspectRatio(1, contentMode: .fit)
                }
            }
            .padding(.bottom, 1)
            .modifier(ContactAttachmentsShift(swipe: model.swipe))
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)

        case .item(let item):
            Group {
                if let attachment = item.attachment {
                    fileRow(item, attachment)
                } else {
                    linkRow(item)
                }
            }
            .modifier(ContactAttachmentsShift(swipe: model.swipe))
        }
    }

    private func fileRow(_ item: ContactAttachmentsItem, _ attachment: TackyAttachment) -> some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            AttachmentBubbleView(
                attachment: attachment,
                message: item.message,
                owner: model.owner,
                chat: item.chat
            )
            Text(caption(item))
                .font(SharedStyle.Fonts.caption2)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            showInChatButton(item)
        }
    }

    private func linkRow(_ item: ContactAttachmentsItem) -> some View {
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
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(item.link)
                        .font(SharedStyle.Fonts.callout)
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .multilineTextAlignment(.leading)
                    Text(caption(item))
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button(.chatMessageActionsCopy, systemImage: "doc.on.doc") {
                UIPasteboard.general.string = item.link
            }
            showInChatButton(item)
        }
    }

    private func mediaCell(_ attachment: TackyAttachment) -> some View {
        let state = model.state(of: attachment)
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
    private func attachmentMenu(_ item: ContactAttachmentsItem, _ attachment: TackyAttachment) -> some View {
        switch model.state(of: attachment) {
        case .loaded(let fileURL, _):
            Button(.chatAttachmentsOpen, systemImage: "eye") {
                view(attachment, fileURL: fileURL)
            }
            showInChatButton(item)
            Button(role: .destructive) {
                Task { await model.remove(attachment) }
            } label: {
                Label(String(localized: "Chat.Attachments.deleteFromCache", defaultValue: "Delete from cache"), systemImage: "trash")
            }

        case .loading:
            Button(role: .destructive) {
                Task { await model.cancel(attachment) }
            } label: {
                Label(String(localized: "Chat.Attachments.cancelDownload", defaultValue: "Cancel download"), systemImage: "xmark.circle")
            }
            showInChatButton(item)

        case .notLoaded, .failed:
            Button {
                Task { await model.fetch(attachment) }
            } label: {
                Label(String(localized: "Chat.Attachments.download", defaultValue: "Download"), systemImage: "arrow.down.circle")
            }
            showInChatButton(item)
        }
    }

    private func open(_ attachment: TackyAttachment) {
        switch model.state(of: attachment) {
        case .loaded(let fileURL, _):
            view(attachment, fileURL: fileURL)

        case .loading:
            Task { await model.cancel(attachment) }

        case .notLoaded, .failed:
            Task { await model.fetch(attachment) }
        }
    }

    private func view(_ attachment: TackyAttachment, fileURL: URL) {
        guard PhotoViewerItem.shows(attachment), let item = model.items.first(where: { $0.attachment == attachment }) else {
            model.viewerURL = fileURL
            return
        }
        PhotoViewerController.present(
            PhotoViewerItem(message: item.message, attachment: attachment),
            showInChat: { showInChat(at: $0) },
            chat: model.chatJID,
            owner: model.owner,
            env: env
        )
    }

    private func showInChatButton(_ item: ContactAttachmentsItem) -> some View {
        Button(String(localized: "Gallery.showInChat", defaultValue: "Show in Chat"), systemImage: "bubble.left") {
            showInChat(at: item.message.timestamp)
        }
    }

    /// the chat, out of the card first: the one it was opened over goes to the message,
    /// else it is opened landed on it, as a search hit is
    private func showInChat(at timestamp: Int64) {
        let (owner, peer) = (model.owner, model.peerJID)
        if let open = modal?.chat ?? chatPane?.chat, open.owner == owner, open.peer == peer {
            if modal == nil { chatPane?.closeInfo() }
            router.leaveModal(modal) { _ in open.goto(timestamp: timestamp) }
            return
        }
        let isRoom = model.chatJID.hasSuffix(RoomAddress.joinSuffix)
        router.leaveModal(modal) { [env, chatPane] router in
            let chat = ChatViewModel(appEnv: env, owner: owner, peer: peer, isRoom: isRoom)
            chat.landingTimestamp = timestamp
            router.showChat(in: chatPane, chat)
        }
    }

    private func caption(_ item: ContactAttachmentsItem) -> String {
        let date = item.date.formatted(date: .abbreviated, time: .shortened)
        let sender = item.message.isOutgoing
            ? String(localized: .chatMessageYou)
            : (item.message.nick.isEmpty ? item.message.fromJID : item.message.nick)
        return sender.isEmpty ? date : "\(sender) · \(date)"
    }

    private static func monthTitle(_ month: Date) -> String {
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

extension ContactAttachmentsTab {
    var emptyIcon: String {
        switch self {
        case .media: "photo.on.rectangle.angled"
        case .files: "folder"
        case .voice: "waveform"
        case .links: "link"
        }
    }
}

/// a row of the card's list under the tabs
enum ContactAttachmentsRow: Equatable, Identifiable, Sendable {
    /// the pictures side by side
    static let columns = 3

    case month(Date)
    case media([ContactAttachmentsItem])
    case item(ContactAttachmentsItem)

    var id: String {
        switch self {
        case .month(let month): "month:\(month.timeIntervalSince1970)"
        case .media(let items): "media:\(items.first?.id ?? "")"
        case .item(let item): item.id
        }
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
