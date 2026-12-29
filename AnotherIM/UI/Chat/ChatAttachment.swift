import QuickLook
import SwiftUI
import UIKit

/// One file in a bubble, drawn by its kind: a sticker bare, a sound with its player, a picture or a video in its own
/// box, any other file a row. A tap loads, calls the load off or opens; the state follows the file service through
/// the chat's one subscription (`AttachmentStateHub`), else one of its own. In a chat its Save, Share and Delete from
/// cache are the message menu's (`ChatAttachmentActions`); outside one (a contact's files) its long press has them.
struct AttachmentBubbleView: View {
    let attachment: TackyAttachment
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID
    /// a cell of a group of pictures: these proportions, filling its width
    var cellAspect: CGFloat?

    @EnvironmentObject private var env: AppEnvironment
    @Environment(\.attachmentStates) private var hub
    @Environment(\.scrollEngineRowResized) private var rowResized
    @Environment(\.chatForGoto) private var chatForGoto
    @State private var state: AttachmentState = .notLoaded
    @State private var preview: UIImage?
    /// The preview's decode, which must not outlive the bubble.
    @State private var previewTask: Task<Void, Never>?
    @State private var viewerURL: URL?
    @State private var shareItem: AttachmentFileItem?
    /// the words after a save, shown a moment over the file
    @State private var savedNotice: String?
    @State private var errorMessage: String?
    @State private var stickerPack: StickerPackRequest?
    /// where the picture is on screen, kept without drawing the bubble again
    @State private var mediaFrame = KitWindowFrame()
    @State private var hiddenForViewer = false

    init(attachment: TackyAttachment, message: TackyMessage, owner: BareJID, chat: BareJID, cellAspect: CGFloat? = nil) {
        self.attachment = attachment
        self.message = message
        self.owner = owner
        self.chat = chat
        self.cellAspect = cellAspect
    }

    var body: some View {
        content
            .task(id: attachment.url) {
                await observe()
            }
            .onChange(of: state) { _, newState in
                loadPreview(for: newState)
            }
            // The preview gave the picture its own proportions: the row is
            // measured again, the reader kept where they are.
            .onChange(of: boxSize) { _, _ in
                if let preview, !attachment.isSticker, preview.size.height > 0 {
                    AttachmentThumbCache.notePreviewAspect(preview.size.width / preview.size.height, url: attachment.url)
                }
                rowResized()
            }
            .onAppear {
                // A decode cut off by a page pushed over the chat.
                if preview == nil { loadPreview(for: state) }
            }
            .onDisappear {
                previewTask?.cancel()
                previewTask = nil
            }
            // Presented by QuickLook itself, with its Done button and swipe to
            // close (BUG_86: embedded in a sheet it had neither).
            .quickLookPreview($viewerURL)
            .sheet(item: $shareItem) { item in
                AttachmentShareSheet(items: [item.url])
            }
            .sharedSheet(item: $stickerPack) { request in
                ChatStickerPackSheet(owner: owner, request: request, hero: preview ?? thumbImage)
            }
            .alert(
                .globalError,
                isPresented: Binding(
                    get: { errorMessage != nil },
                    set: { if !$0 { errorMessage = nil } }
                )
            ) {
                Button(.globalOk, role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .overlay(alignment: .bottom) {
                if let savedNotice {
                    ChatMediaPill(text: savedNotice)
                        .padding(.bottom, SharedStyle.Space.x8)
                        .transition(.opacity)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if attachment.isSticker {
            ChatStickerPicture(attachment: attachment, message: message, image: preview ?? thumbImage, state: state, onTap: stickerTap)
        } else if attachment.isAudio {
            standalone(AttachmentVoiceNoteView(
                attachment: attachment,
                state: state,
                isOutgoing: message.isOutgoing,
                onLoad: { Task { await fetch() } },
                onCancel: { Task { await cancel() } }
            ))
        } else if attachment.isImage || attachment.isVideo {
            standalone(
                ChatMediaBox(
                    attachment: attachment, image: preview ?? thumbImage, aspect: cellAspect ?? mediaAspectRatio, fills: cellAspect != nil,
                    state: state, corners: cellAspect == nil ? .framed : .none, action: primaryAction
                )
                .background(KitWindowFrameProbe(frame: mediaFrame))
                .opacity(hiddenForViewer ? 0 : 1)
            )
        } else {
            standalone(ChatFileRow(attachment: attachment, state: state, isOutgoing: message.isOutgoing, action: primaryAction))
        }
    }

    /// outside a chat the file's own held menu; in one the message's menu has its acts
    @ViewBuilder
    private func standalone(_ face: some View) -> some View {
        if hub == nil {
            face.kitHoldMenu { menu.map { .item($0) } }
        } else {
            face
        }
    }
}

// MARK: - Pictures, videos and stickers
private extension AttachmentBubbleView {
    /// The box's proportions from the row first -- the sender's thumbnail,
    /// the size they declared -- so the box is the same before and after
    /// the picture lands and the row is measured once; the preview's own
    /// only for a picture that came with neither (kept for its next draw).
    var mediaAspectRatio: CGFloat {
        if let thumb = thumbImage, thumb.size.height > 0 {
            return thumb.size.width / thumb.size.height
        }
        if let declared = attachment.declaredAspectRatio {
            return declared
        }
        if let preview, preview.size.height > 0 {
            return preview.size.width / preview.size.height
        }
        return AttachmentThumbCache.previewAspect(url: attachment.url) ?? 4.0 / 3.0
    }

    /// Decoded once (AttachmentThumbCache.swift), not at every body.
    var thumbImage: UIImage? {
        AttachmentThumbCache.thumb(attachment)
    }

    /// What the row's height follows from: a sticker's box, a picture's proportions.
    var boxSize: CGSize {
        if attachment.isSticker { return ChatStickerPicture.size(of: preview ?? thumbImage, attachment: attachment) }
        if attachment.isImage || attachment.isVideo { return CGSize(width: cellAspect ?? mediaAspectRatio, height: 1) }
        return .zero
    }

    /// a sticker in hand opens its pack; one that moves is never fetched, so it opens the pack too
    func stickerTap() {
        switch state {
        case .loaded:
            openStickerPack()

        case .loading:
            Task { await cancel() }

        case .notLoaded, .failed:
            if StickerRules.isStill(mime: attachment.mime, url: attachment.url) {
                Task { await fetch() }
            } else {
                openStickerPack()
            }
        }
    }

    func openStickerPack() {
        stickerPack = StickerPackRequest(uri: message.stickerPackURI, url: attachment.url, mime: attachment.mime, name: message.body)
    }
}

// MARK: - Actions and the menu
private extension AttachmentBubbleView {
    var service: AttachmentService? {
        try? env.attachmentService()
    }

    func primaryAction() {
        switch state {
        case .notLoaded, .failed:
            Task { await fetch() }

        case .loading:
            Task { await cancel() }

        case .loaded(let fileURL, _):
            open(fileURL)
        }
    }

    /// a picture opens in the own viewer over the chat's pictures, anything else in quick look
    func open(_ fileURL: URL) {
        guard PhotoViewerItem.shows(attachment) else {
            viewerURL = fileURL
            return
        }
        // a room's pictures are its `?join` chat's, which the row names; the bare address is a private chat with it
        let chat = message.raw["chat_jid"].stringValue
        PhotoViewerController.present(
            PhotoViewerItem(message: message, attachment: attachment, peerName: chatForGoto.flatMap { $0.isGroupChat ? nil : $0.title }),
            origin: PhotoViewerOrigin(
                frame: mediaFrame.rect,
                cornerRadius: SharedStyle.Radius.small,
                image: preview ?? thumbImage,
                setHidden: { hiddenForViewer = $0 }
            ),
            showInChat: chatForGoto.map { model in { model.goto(timestamp: $0) } },
            chat: chat.isEmpty ? self.chat.rawValue : chat,
            owner: owner,
            env: env,
            isContact: chatForGoto.map { ChatViewModel.autoFetchesAsContact($0.entry) } ?? false
        )
    }

    var menu: [KitMenuItem] {
        ChatAttachmentActions.items(
            attachment,
            state: state,
            open: open,
            fetch: { Task { await fetch() } },
            cancel: { Task { await cancel() } },
            save: save,
            share: { shareItem = AttachmentFileItem(url: $0) },
            remove: { Task { await service?.remove(attachment, account: owner) } }
        )
    }

    func fetch() async {
        guard let service else {
            errorMessage = XMPPError.notRunning.message
            return
        }
        await service.fetch(attachment, account: owner, chat: chat, automatic: false)
    }

    func cancel() async {
        await service?.cancel(attachment, account: owner)
    }

    /// Pictures and videos go to the Photos library, on the mac any file to a folder (`AttachmentSaver`); anything
    /// else on the phone through the share sheet (it has "Save to Files").
    func save(_ fileURL: URL) {
        let attachment = attachment
        Task {
            do {
                guard let saved = try await AttachmentSaver.save(fileURL, name: attachment.name, isVideo: attachment.isVideo) else { return }
                withAnimation { savedNotice = saved }
                try? await Task.sleep(for: .seconds(2))
                withAnimation { savedNotice = nil }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// The file's state, then its changes: through the chat screen's one
    /// subscription (`AttachmentStateHub`), else a subscription of its own.
    func observe() async {
        guard let service else { return }
        let states = hub?.states(of: attachment.url)
        let current = await service.state(of: attachment, account: owner)
        state = current
        hub?.note(current, url: attachment.url)
        loadPreview(for: current)
        if let states {
            for await next in states {
                guard !Task.isCancelled else { return }
                state = next
            }
            return
        }
        let events = await service.events()
        for await event in events {
            guard !Task.isCancelled else { return }
            guard !event.isUpload, event.account == owner, event.url == attachment.url else { continue }
            state = event.state
        }
    }

    func loadPreview(for state: AttachmentState) {
        previewTask?.cancel()
        previewTask = nil
        guard case .loaded(let fileURL, let previewURL) = state else {
            preview = nil
            return
        }
        guard attachment.isImage || attachment.isVideo || attachment.isSticker else { return }
        // A sticker is drawn from its own file: the JPEG preview would lose
        // its transparency. Anything else only from its preview: a picture
        // that made none (too many pixels, not a picture) is not decoded
        // whole here instead, and the bubble keeps the sender's thumbnail.
        let source = attachment.isSticker ? fileURL : previewURL
        guard let source else { return }
        let pixels = attachment.isSticker ? StickerDecoder.maximumPixelSize : AttachmentThumbCache.maximumPixelSize
        if let image = DecodedPreviewCache.cached(at: source, maxPixelSize: pixels, limit: .small) {
            if preview !== image { preview = image }
            return
        }
        previewTask = Task {
            // Both are the sender's, drawn small: never decoded at the size
            // a header declares (`PeerImageDecoder`).
            let image = await DecodedPreviewCache.image(at: source, maxPixelSize: pixels, limit: .small)
            guard !Task.isCancelled else { return }
            preview = image
        }
    }
}

// MARK: - Pictures and videos

/// Where a picture's box stands in its bubble, for its corners: inside the bubble's margins its own small radius all
/// round; a cell of a group square, the group cut to the small radius as a whole.
struct ChatMediaCorners: Equatable {
    var topLeading: CGFloat
    var topTrailing: CGFloat
    var bottomLeading: CGFloat
    var bottomTrailing: CGFloat

    static let none = ChatMediaCorners(topLeading: 0, topTrailing: 0, bottomLeading: 0, bottomTrailing: 0)

    static let framed = ChatMediaCorners(
        topLeading: SharedStyle.Radius.small, topTrailing: SharedStyle.Radius.small,
        bottomLeading: SharedStyle.Radius.small, bottomTrailing: SharedStyle.Radius.small
    )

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

/// A picture or a video: the preview, else the sender's thumbnail, else a plain ground; over it the
/// size until it is loaded, the round load, the progress or the retry in the middle, a video's play and length.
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
                        } else if Self.showsGlyph(state, isVideo: attachment.isVideo) {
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

    /// the plain ground's glyph, only where no round stands over it: under the load's cross it reads as a picture
    /// crossed out
    static func showsGlyph(_ state: AttachmentState, isVideo: Bool) -> Bool {
        guard case .loaded = state else { return false }
        return !isVideo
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
/// the row at 2 : 1, the whole no wider than one box, cut to the small radius as a whole.
struct ChatMediaGroup: View {
    let attachments: [TackyAttachment]
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID

    var body: some View {
        if attachments.count == 1, let attachment = attachments.first {
            AttachmentBubbleView(attachment: attachment, message: message, owner: owner, chat: chat)
        } else {
            VStack(spacing: SharedStyle.Bubble.mediaGap) {
                ForEach(rows, id: \.self) { row in
                    HStack(spacing: SharedStyle.Bubble.mediaGap) {
                        ForEach(row, id: \.self) { index in
                            AttachmentBubbleView(
                                attachment: attachments[index], message: message, owner: owner, chat: chat,
                                cellAspect: row.count == 1 ? 2 : 1
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: ChatMediaMeasure.largest.width)
            .clipShape(ChatMediaCorners.framed.shape)
        }
    }

    private var rows: [[Int]] {
        stride(from: 0, to: attachments.count, by: 2).map { Array($0 ..< min($0 + 2, attachments.count)) }
    }

    /// what goes in the group: pictures and videos, never a sticker
    static func takes(_ attachment: TackyAttachment) -> Bool {
        (attachment.isImage || attachment.isVideo) && !attachment.isSticker && !attachment.isAudio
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
                .font(SharedStyle.Fonts.shapeGlyph(size * 0.3, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Files

/// Any other file: the round 44 (the type's glyph once here, the load, the progress or the retry), the name in the
/// message's type, under it the size, whether the name is unconfirmed, and the state; as wide as its words (style
/// guide 4, Telegram's file row).
struct ChatFileRow: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    let action: () -> Void

    @ScaledMetric(relativeTo: .body) private var side = SharedStyle.Size.floatingButton
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scrollEngineRowResized) private var rowResized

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
                        // at a large text the note goes to the next lines, not cut
                        .lineLimit(isNoted ? nil : 1)
                }
            }
            .padding(.vertical, SharedStyle.Space.x2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(attachment.nameHelp)
        .onChange(of: isNoted) { rowResized() }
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

    private var isNoted: Bool {
        attachment.nameUnconfirmed && (state == .notLoaded || state.isLoaded)
    }

    var subtitle: String {
        let size = attachment.size > 0 ? AttachmentFormatting.byteCount(attachment.size) : ""
        switch state {
        case .notLoaded:
            return attachment.nameNoted(size.isEmpty ? String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load") : size)

        case .loading(let fraction):
            return attachment.size > 0 && fraction > 0 ? AttachmentFormatting.progress(fraction, of: attachment.size) : String(localized: .chatAttachmentsDownloading)

        case .failed:
            return String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed") + " · " + String(localized: .globalRetry)

        case .loaded:
            return attachment.nameNoted(size.isEmpty ? AttachmentNaming.mediaType(for: attachment) : size)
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
