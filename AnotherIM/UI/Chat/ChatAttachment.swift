import Photos
import QuickLook
import SwiftUI
import UIKit

/// One file in a bubble, drawn by its kind: a sticker bare, a sound on the chat's player, a picture or a video in
/// its own box, any other file a row. A tap loads, calls the load off or opens; the state follows the file service
/// through the chat's one subscription (`AttachmentStateHub`), else one of its own. Outside a chat (a contact's
/// files) it is `standalone` and carries its own Save, Share and Delete from cache; in a chat those are the
/// message menu's.
struct ChatAttachment: View {
    let attachment: TackyAttachment
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID
    /// where the box stands in its bubble: its corners
    var corners = ChatMediaCorners.framed
    /// a cell of a group of pictures: these proportions, filling its width
    var cellAspect: CGFloat?
    var standalone = false

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.attachmentStates) private var hub
    @Environment(\.scrollEngineRowResized) private var rowResized
    @Environment(\.chatAudio) private var chatAudio
    @Environment(\.chatAutoFetchesAsContact) private var autoFetchesAsContact
    @Environment(\.showInChat) private var showInChat
    @State private var state: AttachmentState = .notLoaded
    @State private var preview: UIImage?
    @State private var viewerURL: URL?
    @State private var photos: ChatPhotoViewerRequest?
    @State private var stickerPack: StickerPackRequest?
    @State private var shareItem: AttachmentFileItem?
    /// the viewer's Show in Chat, done once the viewer is down
    @State private var afterViewer: (() -> Void)?
    @State private var mediaFrame = KitWindowFrame()
    @State private var hiddenForViewer = false

    var body: some View {
        content
            .task(id: attachment.url) { await observe() }
            .task(id: previewSource) { await decodePreview() }
            .onChange(of: aspect) { _, _ in rowResized() }
            .quickLookPreview($viewerURL)
            .photoViewerCover(item: $photos, onDismiss: {
                hiddenForViewer = false
                afterViewer?()
                afterViewer = nil
            }, content: { request in
                PhotoViewerScreen(
                    source: request.source,
                    openedID: request.openedID,
                    load: request.load,
                    onShowInChat: showInChat.map { show in { stamp in afterViewer = { show(stamp) } } },
                    origin: request.origin,
                    onClose: { $photos.setQuietly(nil) }
                )
            })
            .modifier(ChatAttachmentStandalone(isOn: standalone, attachment: attachment, message: message, owner: owner, state: state, onOpen: open, onFetch: fetch, onShowInChat: showInChat, shareItem: $shareItem))
    }

    @ViewBuilder private var content: some View {
        if attachment.isSticker {
            ChatStickerPicture(attachment: attachment, message: message, image: preview ?? thumb, state: state, onTap: stickerTap)
                .sheet(item: $stickerPack) { request in
                    ChatStickerPackSheet(owner: owner, request: request, hero: preview ?? thumb)
                }
        } else if attachment.isAudio, let chatAudio {
            ChatAudioBubble(attachment: attachment, state: state, isOutgoing: message.isOutgoing, player: chatAudio, onLoad: fetch, onCancel: cancel)
        } else if attachment.isAudio {
            ChatAudioBubbleAlone(attachment: attachment, state: state, isOutgoing: message.isOutgoing, onLoad: fetch, onCancel: cancel)
        } else if attachment.isImage || attachment.isVideo {
            ChatMediaBox(attachment: attachment, image: preview ?? thumb, aspect: cellAspect ?? aspect, fills: cellAspect != nil, state: state, corners: corners, action: primary)
                .background(KitWindowFrameProbe(frame: mediaFrame))
                .opacity(hiddenForViewer ? 0 : 1)
        } else {
            ChatFileRow(attachment: attachment, state: state, isOutgoing: message.isOutgoing, action: primary)
        }
    }

    /// the sender's thumbnail, decoded once ahead (`AttachmentThumbCache`)
    private var thumb: UIImage? {
        AttachmentThumbCache.thumb(attachment)
    }

    /// the box's proportions from the row first, so it is the same before and after the picture lands
    private var aspect: CGFloat {
        if let thumb, thumb.size.height > 0 { return thumb.size.width / thumb.size.height }
        if let declared = attachment.declaredAspectRatio { return declared }
        if let preview, preview.size.height > 0 { return preview.size.width / preview.size.height }
        return AttachmentThumbCache.previewAspect(url: attachment.url) ?? 4.0 / 3.0
    }

    /// a sticker from its own file (the preview would lose its transparency), a picture or a video from its preview
    private var previewSource: URL? {
        guard case .loaded(let file, let previewURL) = state else { return nil }
        if attachment.isSticker { return file }
        return attachment.isImage || attachment.isVideo ? previewURL : nil
    }

    private func decodePreview() async {
        guard let source = previewSource else {
            preview = nil
            return
        }
        let sticker = attachment.isSticker
        if let cached = AttachmentThumbCache.cachedPreview(at: source, sticker: sticker) {
            preview = cached
        } else {
            let image = await AttachmentThumbCache.preview(at: source, sticker: sticker)
            guard !Task.isCancelled else { return }
            preview = image
        }
        if let preview, !sticker, preview.size.height > 0 {
            AttachmentThumbCache.notePreviewAspect(preview.size.width / preview.size.height, url: attachment.url)
        }
    }

    private func observe() async {
        guard let service = try? env.attachmentService() else { return }
        let states = hub?.states(of: attachment.url)
        let current = await service.state(of: attachment, account: owner)
        state = current
        hub?.note(current, url: attachment.url)
        if let states {
            for await next in states {
                guard !Task.isCancelled else { return }
                state = next
            }
            return
        }
        for await event in await service.events() {
            guard !Task.isCancelled else { return }
            guard !event.isUpload, event.account == owner, event.url == attachment.url else { continue }
            state = event.state
        }
    }

    private func primary() {
        switch state {
        case .notLoaded, .failed: fetch()
        case .loading: cancel()
        case .loaded(let file, _): open(file)
        }
    }

    /// a picture opens in the own viewer over the chat's pictures (plan item 17), anything else in quick look
    private func open(_ file: URL) {
        guard PhotoViewerItem.shows(attachment), let api = try? env.api(), let attachments = try? env.attachmentService() else {
            viewerURL = file
            return
        }
        let opened = PhotoViewerItem(message: message, attachment: attachment)
        // a room's pictures are its `?join` chat's, which the row names; the bare address is a private chat with it
        let rowChat = message.raw["chat_jid"].stringValue
        let origin = standalone ? nil : PhotoViewerOrigin(place: mediaFrame, corners: corners, image: preview ?? thumb) { hiddenForViewer = $0 }
        $photos.setQuietly(ChatPhotoViewerRequest(
            source: PhotoViewerSource(opened: opened, api: api, owner: owner, chat: rowChat.isEmpty ? chat.rawValue : rowChat),
            openedID: opened.id,
            load: PhotoViewerScreen.loader(attachments: attachments, owner: owner, chat: chat, isContact: autoFetchesAsContact),
            origin: origin
        ))
    }

    private func fetch() {
        let attachment = attachment
        let owner = owner
        let chat = chat
        Task { await (try? env.attachmentService())?.fetch(attachment, account: owner, chat: chat, automatic: false) }
    }

    private func cancel() {
        let attachment = attachment
        let owner = owner
        Task { await (try? env.attachmentService())?.cancel(attachment, account: owner) }
    }

    /// a sticker in hand opens its pack; one that moves is never fetched, so it opens the pack too
    private func stickerTap() {
        switch state {
        case .loaded:
            openPack()

        case .loading:
            cancel()

        case .notLoaded, .failed:
            if StickerRules.isStill(mime: attachment.mime, url: attachment.url) { fetch() } else { openPack() }
        }
    }

    private func openPack() {
        stickerPack = StickerPackRequest(uri: message.stickerPackURI, url: attachment.url, mime: attachment.mime, name: message.body)
    }
}

// MARK: - Pictures and videos

/// Where a picture's box stands in its bubble, for its corners: alone it follows the bubble's own corners 2 in
/// (the bubble's radius less 2, its joined corners too); over a caption its foot is square; inside the bubble's
/// margins (under a name, a quote, beside other files) its own small radius all round.
struct ChatMediaCorners: Equatable {
    var topLeading: CGFloat
    var topTrailing: CGFloat
    var bottomLeading: CGFloat
    var bottomTrailing: CGFloat

    static let none = ChatMediaCorners(topLeading: 0, topTrailing: 0, bottomLeading: 0, bottomTrailing: 0)

    static let framed = ChatMediaCorners(topLeading: SharedStyle.Radius.small, topTrailing: SharedStyle.Radius.small, bottomLeading: SharedStyle.Radius.small, bottomTrailing: SharedStyle.Radius.small)

    /// the corners of a box at the bubble's edge, 2 in: `top` and `bottom` say which of its edges meet the bubble's
    static func edge(isOwn: Bool, joinsAbove: Bool, joinsBelow: Bool, top: Bool, bottom: Bool) -> ChatMediaCorners {
        let inset = SharedStyle.Bubble.mediaInset
        let round = SharedStyle.Radius.bubble - inset
        let joinedTop = (joinsAbove ? SharedStyle.Radius.bubbleJoined : SharedStyle.Radius.bubble) - inset
        let joinedBottom = (joinsBelow ? SharedStyle.Radius.bubbleJoined : SharedStyle.Radius.bubble) - inset
        let inner = SharedStyle.Radius.mediaInner
        return ChatMediaCorners(
            topLeading: top ? (isOwn ? round : joinedTop) : inner,
            topTrailing: top ? (isOwn ? joinedTop : round) : inner,
            bottomLeading: bottom ? (isOwn ? round : joinedBottom) : inner,
            bottomTrailing: bottom ? (isOwn ? joinedBottom : round) : inner
        )
    }

    var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            cornerRadii: RectangleCornerRadii(topLeading: topLeading, bottomLeading: bottomLeading, bottomTrailing: bottomTrailing, topTrailing: topTrailing),
            style: .continuous
        )
    }
}

/// The box's size: the picture's own proportions fitted into 300 × 380 and the column, no narrower than 170 nor
/// lower than 74; what does not fit is cut from the middle (style guide 4, Telegram's media measures).
enum ChatMediaMeasure {
    static let largest = CGSize(width: 300, height: 380)
    static let least = CGSize(width: 170, height: 74)

    static func size(aspect: CGFloat, width limit: CGFloat?) -> CGSize {
        let ratio = aspect.isFinite && aspect > 0 ? aspect : 4.0 / 3.0
        let fitted = min(largest.width, largest.height * ratio)
        let width = max(least.width, min(fitted, limit ?? largest.width))
        let height = min(largest.height, max(least.height, (width / ratio).rounded()))
        return CGSize(width: width.rounded(), height: height)
    }
}

/// A box of the measure's size for whatever is laid in it; a cell of a group of pictures fills the width it is
/// given at the cell's own proportions instead.
struct ChatMediaFrame: Layout {
    let aspect: CGFloat
    var fills = false

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout Void) -> CGSize {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        guard fills else { return ChatMediaMeasure.size(aspect: aspect, width: width) }
        let side = min(width ?? ChatMediaMeasure.largest.width, ChatMediaMeasure.largest.width)
        return CGSize(width: side, height: (side / aspect).rounded())
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout Void) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}

/// A picture or a video: the preview, else the sender's thumbnail, else a plain ground with its glyph; over it
/// the size until it is loaded, the round load, the progress or the retry in the middle, a video's play and length.
struct ChatMediaBox: View {
    let attachment: TackyAttachment
    let image: UIImage?
    let aspect: CGFloat
    var fills = false
    let state: AttachmentState
    let corners: ChatMediaCorners
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ChatMediaFrame(aspect: aspect, fills: fills) {
                // the ground sets the box, the picture filling it is laid over and cut to it
                Rectangle()
                    .fill(SharedStyle.Colors.Elements.inactive.opacity(0.18))
                    .overlay {
                        if let image {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                        } else {
                            Image(systemName: attachment.isVideo ? "video" : "photo")
                                .font(SharedStyle.Fonts.title)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                    .overlay { middle }
                    .overlay(alignment: .topLeading) { corner }
                .clipShape(corners.shape)
                .contentShape(corners.shape)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(ChatAttachmentWords.state(state))
    }

    @ViewBuilder private var middle: some View {
        switch state {
        case .notLoaded:
            ChatMediaRound(systemImage: "arrow.down")

        case .loading(let fraction):
            AttachmentProgressRing(fraction: fraction)

        case .failed:
            ChatMediaRound(systemImage: "arrow.clockwise")

        case .loaded:
            if attachment.isVideo { ChatMediaRound(systemImage: "play.fill") }
        }
    }

    /// the size until it is here, a video's length
    @ViewBuilder private var corner: some View {
        let words = cornerWords
        if !words.isEmpty {
            ChatMediaPill(text: words)
                .padding(SharedStyle.Space.x6)
        }
    }

    private var cornerWords: String {
        var parts: [String] = []
        if attachment.isVideo, attachment.durationMilliseconds > 0 {
            parts.append(AttachmentFormatting.duration(milliseconds: attachment.durationMilliseconds))
        }
        switch state {
        case .notLoaded, .failed:
            if attachment.size > 0 { parts.append(AttachmentFormatting.byteCount(attachment.size)) }

        case .loading(let fraction):
            if attachment.size > 0, fraction > 0 {
                parts.append(AttachmentFormatting.progress(fraction, of: attachment.size))
            }

        case .loaded:
            break
        }
        return parts.joined(separator: " · ")
    }

    private var label: String {
        if !attachment.name.isEmpty { return attachment.name }
        return attachment.isVideo
            ? String(localized: "Chat.attachment.video", defaultValue: "Video")
            : String(localized: "Chat.attachment.photo", defaultValue: "Photo")
    }
}

/// A message's pictures and videos: one in its own box; more in rows of two squares 2 apart, an odd last one across
/// the row at 2 : 1, the whole no wider than one box, its outer corners the group's.
struct ChatMediaGroup: View {
    let attachments: [TackyAttachment]
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID
    let corners: ChatMediaCorners

    var body: some View {
        if attachments.count == 1, let attachment = attachments.first {
            ChatAttachment(attachment: attachment, message: message, owner: owner, chat: chat, corners: corners)
        } else {
            VStack(spacing: SharedStyle.Bubble.mediaGap) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: SharedStyle.Bubble.mediaGap) {
                        ForEach(row, id: \.self) { index in
                            ChatAttachment(
                                attachment: attachments[index],
                                message: message,
                                owner: owner,
                                chat: chat,
                                corners: .none,
                                cellAspect: row.count == 1 ? 2 : 1
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: ChatMediaMeasure.largest.width)
            .clipShape(corners.shape)
        }
    }

    private var rows: [[Int]] {
        stride(from: 0, to: attachments.count, by: 2).map { Array($0 ..< min($0 + 2, attachments.count)) }
    }
}

/// Words on a picture: white on a dark capsule.
struct ChatMediaPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(SharedStyle.Fonts.caption2.monospacedDigit())
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(SharedStyle.Label.badge)
            .background(.black.opacity(SharedStyle.Dim.overMedia), in: Capsule())
    }
}

/// The round control in the middle of a picture: load, retry, play.
struct ChatMediaRound: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(SharedStyle.Fonts.title3.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: SharedStyle.Size.floatingButton, height: SharedStyle.Size.floatingButton)
            .background(.black.opacity(SharedStyle.Dim.overMedia), in: Circle())
            .accessibilityHidden(true)
    }
}

/// A transfer's progress: a white arc on a dark round, the cross in it that calls it off.
struct AttachmentProgressRing: View {
    let fraction: Double
    var size: CGFloat = SharedStyle.Size.floatingButton
    var lineWidth: CGFloat = 2.5

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(SharedStyle.Dim.overMedia))
            Circle()
                .trim(from: 0, to: min(1, max(0.04, fraction)))
                .stroke(.white, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .padding(lineWidth * 2)
            Image(systemName: "xmark")
                .font(.system(size: size * 0.3, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Files

/// Any other file: the round 44 (the type's glyph once here, the load, the progress or the retry), the name in the
/// message's type, under it the size and the state; as wide as its words (style guide 4, Telegram's file row).
struct ChatFileRow: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var side = SharedStyle.Size.floatingButton
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: SharedStyle.Space.x8) {
                round
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(AttachmentNaming.displayName(for: attachment))
                        .font(SharedStyle.Fonts.messageText)
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(subtitle)
                        .font(SharedStyle.Fonts.footnote.monospacedDigit())
                        // red does not read on our own accent bubble in the dark: the words' colour there
                        .foregroundStyle(isFailed && !onAccent ? SharedStyle.Colors.Status.red : ink.opacity(0.7))
                        .lineLimit(1)
                }
            }
            .padding(.vertical, SharedStyle.Space.x2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(ChatAttachmentWords.state(state))
    }

    @ViewBuilder private var round: some View {
        ZStack {
            Circle().fill(onAccent ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(SharedStyle.Colors.Elements.activeFill))
            switch state {
            case .loading(let fraction):
                Circle()
                    .trim(from: 0, to: min(1, max(0.04, fraction)))
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(SharedStyle.Space.x4)
                Image(systemName: "xmark")
                    .font(SharedStyle.Fonts.footnote.weight(.bold))
                    .foregroundStyle(.white)

            default:
                Image(systemName: glyph)
                    .font(SharedStyle.Fonts.title3.weight(.medium))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }

    private var glyph: String {
        switch state {
        case .notLoaded: "arrow.down"
        case .failed: "arrow.clockwise"
        default: AttachmentFormatting.iconName(mediaType: AttachmentNaming.mediaType(for: attachment))
        }
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private var subtitle: String {
        let size = attachment.size > 0 ? AttachmentFormatting.byteCount(attachment.size) : ""
        switch state {
        case .notLoaded:
            return size.isEmpty ? String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load") : size

        case .loading(let fraction):
            return attachment.size > 0 && fraction > 0 ? AttachmentFormatting.progress(fraction, of: attachment.size) : String(localized: .chatAttachmentsDownloading)

        case .failed:
            return String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed") + " · " + String(localized: .globalRetry)

        case .loaded:
            return size.isEmpty ? AttachmentNaming.mediaType(for: attachment) : size
        }
    }

    /// our own bubble is the accent in the dark
    private var onAccent: Bool {
        isOutgoing && colorScheme == .dark
    }

    private var ink: Color {
        isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }
}

// MARK: - Stickers

/// A sticker (XEP-0449) as anotherim-js draws one: the picture alone, at most 192 a side in its own proportions;
/// until it is here a dim square with the load or the progress; one that moves is never fetched, its emoji
/// stands for it.
struct ChatStickerPicture: View {
    let attachment: TackyAttachment
    let message: TackyMessage
    let image: UIImage?
    let state: AttachmentState
    let onTap: () -> Void

    static let side: CGFloat = 192

    var body: some View {
        Button(action: onTap) {
            ZStack {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else if !StickerRules.isStill(mime: attachment.mime, url: attachment.url) {
                    Text(name)
                        .font(.system(size: 96))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                } else {
                    RoundedRectangle(cornerRadius: SharedStyle.Radius.medium, style: .continuous)
                        .fill(SharedStyle.Colors.Elements.inactive.opacity(0.12))
                    switch state {
                    case .loading(let fraction): AttachmentProgressRing(fraction: fraction)
                    case .notLoaded: ChatMediaRound(systemImage: "arrow.down")
                    case .failed: ChatMediaRound(systemImage: "arrow.clockwise")
                    case .loaded: EmptyView()
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private var name: String {
        message.body.isEmpty ? String(localized: "Stickers.sticker", defaultValue: "Sticker") : message.body
    }

    /// reserved from whichever size is known, so the row does not jump when the picture lands
    private var size: CGSize {
        let known: CGSize? = image.map(\.size) ?? attachment.declaredAspectRatio.map { CGSize(width: $0, height: 1) }
        guard let known, known.width > 0, known.height > 0 else { return CGSize(width: 160, height: 160) }
        let scale = Self.side / max(known.width, known.height)
        return CGSize(width: (known.width * scale).rounded(), height: (known.height * scale).rounded())
    }
}

/// A received sticker's pack, in a sheet over the chat: added from there.
struct ChatStickerPackSheet: View {
    let owner: BareJID
    let request: StickerPackRequest
    let hero: UIImage?

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let library = StickerLibrary.for(account: owner.rawValue, environment: env)
        NavigationStack {
            StickerPackView(library: library, request: request, hero: hero)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Stickers.done", defaultValue: "Done")) { dismiss() }
                    }
                }
                .stickerDestinations(library)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Outside a chat

/// A contact's files: the long press offers Open, Save, Share and Delete from cache, as the message menu does in
/// a chat.
private struct ChatAttachmentStandalone: ViewModifier {
    let isOn: Bool
    let attachment: TackyAttachment
    let message: TackyMessage
    let owner: BareJID
    let state: AttachmentState
    let onOpen: (URL) -> Void
    let onFetch: () -> Void
    let onShowInChat: (@MainActor (Int64) -> Void)?
    @Binding var shareItem: AttachmentFileItem?

    @EnvironmentObject private var env: AppEnvironment

    func body(content: Content) -> some View {
        if isOn {
            content
                .kitHoldMenu {
                    var items = ChatAttachmentActions.items(attachment, state: state, open: onOpen, fetch: onFetch, save: save, share: { shareItem = AttachmentFileItem(url: $0) }, remove: remove)
                    if let onShowInChat {
                        let stamp = message.timestamp
                        items.append(.showInChat { onShowInChat(stamp) })
                    }
                    return items.map { .item($0) }
                }
                .sheet(item: $shareItem) { item in
                    KitActivitySheet(items: [item.url])
                }
        } else {
            content
        }
    }

    private func save(_ file: URL) {
        let isVideo = attachment.isVideo
        Task { try? await AttachmentPhotoSaver.save(file, isVideo: isVideo) }
    }

    private func remove() {
        let attachment = attachment
        let owner = owner
        Task { await (try? env.attachmentService())?.remove(attachment, account: owner) }
    }
}

/// A file's actions by its state, for the message menu and a contact's files: once here Open, Save (a picture or a
/// video to Photos, any other file through the share sheet), Share… and Delete from cache; while it loads Cancel
/// download; else Download.
enum ChatAttachmentActions {
    @MainActor
    static func items(
        _ attachment: TackyAttachment,
        state: AttachmentState,
        open: ((URL) -> Void)?,
        fetch: @escaping () -> Void,
        cancel: (() -> Void)? = nil,
        save: @escaping (URL) -> Void,
        share: @escaping (URL) -> Void,
        remove: @escaping () -> Void
    ) -> [KitMenuItem] {
        switch state {
        case .loaded(let file, _):
            let toPhotos = attachment.isImage || attachment.isVideo
            var items: [KitMenuItem] = []
            if let open {
                items.append(KitMenuItem(id: "file.open", title: String(localized: .chatAttachmentsOpen), systemImage: "eye") { open(file) })
            }
            items.append(KitMenuItem(id: "file.save", title: String(localized: .globalSave), systemImage: toPhotos ? "square.and.arrow.down" : "folder") {
                if toPhotos { save(file) } else { share(file) }
            })
            items.append(KitMenuItem(id: "file.share", title: String(localized: .chatAttachmentsShare), systemImage: "square.and.arrow.up") { share(file) })
            items.append(KitMenuItem(
                id: "file.remove",
                title: String(localized: "Chat.Attachments.deleteFromCache", defaultValue: "Delete from cache"),
                systemImage: "trash",
                role: .destructive,
                action: remove
            ))
            return items

        case .loading:
            guard let cancel else { return [] }
            return [KitMenuItem(id: "file.cancel", title: String(localized: "Chat.Attachments.cancelDownload", defaultValue: "Cancel download"), systemImage: "xmark.circle", action: cancel)]

        case .notLoaded, .failed:
            guard attachment.unreadable.isEmpty else { return [] }
            return [KitMenuItem(id: "file.download", title: String(localized: "Chat.Attachments.download", defaultValue: "Download"), systemImage: "arrow.down.circle", action: fetch)]
        }
    }
}

/// What VoiceOver hears of a file's state.
enum ChatAttachmentWords {
    static func state(_ state: AttachmentState) -> String {
        switch state {
        case .notLoaded: String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load")
        case .loading: String(localized: .chatAttachmentsDownloading)
        case .failed: String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed")
        case .loaded: ""
        }
    }
}

// MARK: - Pieces

/// Saving a picture or a video to the Photos library.
enum AttachmentPhotoSaver {
    static func save(_ fileURL: URL, isVideo: Bool) async throws {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            throw XMPPError(.unsupported, String(localized: "Chat.Attachments.photosDenied", defaultValue: "Allow access to Photos in Settings to save"))
        }
        try await PHPhotoLibrary.shared().performChanges {
            let request = isVideo
                ? PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
                : PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            // dated when saved, so it is at the end of the library, not where it was taken
            request?.creationDate = .now
        }
    }
}

enum AttachmentFormatting {
    static func byteCount(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    /// "1.2 MB / 4 MB" while it loads
    static func progress(_ fraction: Double, of total: Int64) -> String {
        "\(byteCount(Int64(Double(total) * min(1, max(0, fraction))))) / \(byteCount(total))"
    }

    /// `m:ss`, or `h:mm:ss` past an hour.
    static func duration(milliseconds: Int64) -> String {
        let totalSeconds = Int(max(0, milliseconds) / 1000)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func iconName(mediaType: String) -> String {
        let mediaType = mediaType.lowercased()
        if mediaType.hasPrefix("image/") { return "photo" }
        if mediaType.hasPrefix("video/") { return "video" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == "application/pdf" { return "doc.richtext" }
        if mediaType.hasPrefix("text/") { return "doc.text" }
        if mediaType.contains("zip") || mediaType.contains("compressed") { return "doc.zipper" }
        return "doc"
    }
}

/// A file URL as a sheet item.
struct AttachmentFileItem: Identifiable, Equatable, Sendable {
    let url: URL

    var id: String { url.absoluteString }
}
