import AVFoundation
import Photos
import QuickLook
import SwiftUI
import UIKit

/// One attachment inside a message bubble: a picture or a video with the
/// sender's thumbnail until the file is here, a voice note or any sound with a player, a
/// sticker as a bare picture whose tap opens its pack, anything else as a
/// file row. Taps load, cancel or open; a long press offers Save, Share and
/// Delete from cache. The state comes from `AttachmentService` and follows
/// its event stream.
struct AttachmentBubbleView: View {
    let attachment: TackyAttachment
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID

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
    @State private var savedNotice = false
    @State private var errorMessage: String?
    @State private var stickerPack: StickerPackRequest?
    /// where the picture is on screen, kept without drawing the bubble again
    @State private var mediaFrame = MediaFrame()
    @State private var hiddenForViewer = false

    init(attachment: TackyAttachment, message: TackyMessage, owner: BareJID, chat: BareJID) {
        self.attachment = attachment
        self.message = message
        self.owner = owner
        self.chat = chat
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
            .sheet(item: $stickerPack) { request in
                stickerPackSheet(request)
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
                if savedNotice {
                    Text(String(localized: "Chat.Attachments.savedToPhotos", defaultValue: "Saved to Photos"))
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, SharedStyle.Space.x12)
                        .padding(.vertical, SharedStyle.Space.x8)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(.bottom, SharedStyle.Space.x8)
                        .transition(.opacity)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if attachment.isSticker {
            stickerView
        } else if attachment.isAudio {
            AttachmentVoiceNoteView(
                attachment: attachment,
                state: state,
                isOutgoing: message.isOutgoing,
                onLoad: { Task { await fetch() } },
                onCancel: { Task { await cancel() } }
            )
            .contextMenu { menu }
        } else if attachment.isImage || attachment.isVideo {
            mediaView
                .contextMenu { menu }
        } else {
            fileRow
                .contextMenu { menu }
        }
    }
}

// MARK: - Pictures, videos and stickers
private extension AttachmentBubbleView {
    static let mediaMaximumWidth: CGFloat = 260
    static let mediaMaximumHeight: CGFloat = 320

    /// The longest side of a sticker (anotherim-js message-row.ts: at most
    /// 192 pixels a side, its own shape kept).
    static let stickerSide: CGFloat = 192

    /// A sticker (XEP-0449) as anotherim-js draws one (message-row.ts
    /// `#sticker`, `#stillSticker`): the picture alone, no frame, at most
    /// 192 points a side in its own proportions; until it is here a dim
    /// square with the load or the progress on it. One that moves (a video
    /// sticker, Telegram's Lottie) is never fetched nor played: its
    /// thumbnail, else its emoji large. A tap on a sticker in hand opens its
    /// pack, where it can be added (the sticker pack sheet).
    var stickerView: some View {
        Button(action: stickerTap) {
            ZStack {
                if let image = preview ?? thumbImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else if !isStillSticker {
                    Text(stickerName)
                        .font(.system(size: 96))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                } else {
                    RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                        .fill(SharedStyle.Colors.Elements.inactive.opacity(0.12))
                    stickerOverlay
                }
            }
            .frame(width: stickerSize.width, height: stickerSize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(stickerName)
    }

    @ViewBuilder
    var stickerOverlay: some View {
        switch state {
        case .loading(let fraction):
            AttachmentProgressRing(fraction: fraction)

        case .notLoaded, .failed:
            Image(systemName: state == .notLoaded ? "arrow.down.circle" : "arrow.clockwise.circle")
                .font(.system(size: 32))
                .foregroundStyle(SharedStyle.Colors.Text.sub)

        case .loaded:
            EmptyView()
        }
    }

    /// A still picture; a video or a Lottie sticker is not fetched here.
    var isStillSticker: Bool {
        StickerRules.isStill(mime: attachment.mime, url: attachment.url)
    }

    /// The sticker's text (an emoji most often), its name for the reader.
    var stickerName: String {
        message.body.isEmpty ? String(localized: "Stickers.sticker", defaultValue: "Sticker") : message.body
    }

    /// The box, reserved from whichever size is known, so the row does not
    /// jump when the picture lands.
    var stickerSize: CGSize {
        let side = Self.stickerSide
        let known: CGSize? = (preview ?? thumbImage).map(\.size)
            ?? attachment.declaredAspectRatio.map { CGSize(width: $0, height: 1) }
        guard let known, known.width > 0, known.height > 0 else { return CGSize(width: 160, height: 160) }
        let scale = side / max(known.width, known.height)
        return CGSize(width: (known.width * scale).rounded(), height: (known.height * scale).rounded())
    }

    func stickerTap() {
        switch state {
        case .loaded:
            openStickerPack()

        case .loading:
            Task { await cancel() }

        case .notLoaded, .failed:
            if isStillSticker {
                Task { await fetch() }
            } else {
                openStickerPack()
            }
        }
    }

    func openStickerPack() {
        stickerPack = StickerPackRequest(
            uri: message.stickerPackURI,
            url: attachment.url,
            mime: attachment.mime,
            name: message.body
        )
    }

    func stickerPackSheet(_ request: StickerPackRequest) -> some View {
        let library = StickerLibrary.for(account: owner.rawValue, environment: env)
        return NavigationStack {
            StickerPackView(library: library, request: request, hero: preview ?? thumbImage)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(String(localized: "Stickers.done", defaultValue: "Done")) {
                            stickerPack = nil
                        }
                    }
                }
                .stickerDestinations(library)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    var mediaView: some View {
        Button(action: primaryAction) {
            ZStack {
                RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                    .fill(SharedStyle.Colors.Elements.inactive.opacity(0.18))

                if let image = preview ?? thumbImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    VStack(spacing: SharedStyle.Space.x4) {
                        Image(systemName: attachment.isVideo ? "video.fill" : "photo.fill")
                            .font(SharedStyle.Fonts.largeTitle)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                        if !attachment.name.isEmpty {
                            Text(attachment.name)
                                .font(SharedStyle.Fonts.subheadline)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, SharedStyle.Space.x8)
                        }
                    }
                }

                mediaOverlay
            }
            .frame(maxWidth: Self.mediaMaximumWidth)
            .aspectRatio(mediaAspectRatio, contentMode: .fit)
            .frame(maxHeight: Self.mediaMaximumHeight)
            .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
            .contentShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { mediaFrame.rect = $0 }
            .opacity(hiddenForViewer ? 0 : 1)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.name.isEmpty ? String(localized: .chatMessageReplyAttachment) : attachment.name)
    }

    @ViewBuilder
    var mediaOverlay: some View {
        switch state {
        case .notLoaded:
            VStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(SharedStyle.Fonts.title2)
                Text(String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load"))
                    .font(SharedStyle.Fonts.caption2)
                if attachment.size > 0 {
                    Text(AttachmentFormatting.byteCount(attachment.size))
                        .font(SharedStyle.Fonts.caption2)
                }
            }
            .foregroundStyle(.white)
            .padding(10)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))

        case .loading(let fraction):
            AttachmentProgressRing(fraction: fraction)

        case .failed:
            VStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle.fill")
                    .font(SharedStyle.Fonts.title2)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                Text(String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed"))
                    .font(SharedStyle.Fonts.caption2)
                Text(String(localized: .globalRetry))
                    .font(SharedStyle.Fonts.caption2)
                    .underline()
            }
            .foregroundStyle(.white)
            .padding(10)
            .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))

        case .loaded:
            if attachment.isVideo {
                ZStack(alignment: .bottomTrailing) {
                    Color.clear
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.white)
                        .shadow(radius: 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if attachment.durationMilliseconds > 0 {
                        Text(AttachmentFormatting.duration(milliseconds: attachment.durationMilliseconds))
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(.black.opacity(0.5), in: Capsule())
                            .padding(6)
                    }
                }
            }
        }
    }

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
        if attachment.isSticker { return stickerSize }
        if attachment.isImage || attachment.isVideo { return CGSize(width: mediaAspectRatio, height: 1) }
        return .zero
    }
}

// MARK: - Files
private extension AttachmentBubbleView {
    var fileRow: some View {
        Button(action: primaryAction) {
            HStack(spacing: SharedStyle.Space.x12) {
                ZStack {
                    RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                        .fill(SharedStyle.Colors.Elements.inactive.opacity(0.14))
                        .frame(width: 44, height: 44)
                    switch state {
                    case .loading(let fraction):
                        AttachmentProgressRing(fraction: fraction, size: 28, lineWidth: 3)

                    default:
                        Image(systemName: AttachmentFormatting.iconName(mediaType: AttachmentNaming.mediaType(for: attachment)))
                            .font(SharedStyle.Fonts.title2)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(AttachmentNaming.displayName(for: attachment))
                        .font(SharedStyle.Fonts.callout.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(fileSubtitle)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(fileSubtitleColor)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: fileTrailingIcon)
                    .foregroundStyle(SharedStyle.Colors.Elements.inactive)
            }
            .padding(.vertical, 2)
            .frame(maxWidth: Self.mediaMaximumWidth, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var fileSubtitle: String {
        let size = attachment.size > 0 ? AttachmentFormatting.byteCount(attachment.size) : ""
        switch state {
        case .notLoaded:
            let tap = String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load")
            return size.isEmpty ? tap : "\(size) · \(tap)"

        case .loading:
            return String(localized: .chatAttachmentsDownloading)

        case .failed:
            return String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed") + " · " + String(localized: .globalRetry)

        case .loaded:
            return size.isEmpty ? AttachmentNaming.mediaType(for: attachment) : size
        }
    }

    var fileSubtitleColor: Color {
        if case .failed = state { return SharedStyle.Colors.Status.red }
        return SharedStyle.Colors.Text.sub
    }

    var fileTrailingIcon: String {
        switch state {
        case .notLoaded: "arrow.down.circle"
        case .loading: "xmark.circle"
        case .failed: "arrow.clockwise.circle"
        case .loaded: "chevron.right"
        }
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

    func open(_ fileURL: URL) {
        guard PhotoViewerItem.shows(attachment) else {
            viewerURL = fileURL
            return
        }
        let chat = message.raw["chat_jid"].stringValue
        PhotoViewerController.present(
            PhotoViewerItem(message: message, attachment: attachment),
            origin: PhotoViewerOrigin(
                frame: mediaFrame.rect,
                cornerRadius: SharedStyle.CornerRadius.default,
                image: preview ?? thumbImage,
                setHidden: { hiddenForViewer = $0 }
            ),
            showInChat: chatForGoto.map { model in { model.goto(timestamp: $0) } },
            chat: chat.isEmpty ? self.chat.rawValue : chat,
            owner: owner,
            env: env
        )
    }

    @ViewBuilder
    var menu: some View {
        switch state {
        case .loaded(let fileURL, _):
            Button(.chatAttachmentsOpen, systemImage: "eye") {
                open(fileURL)
            }
            Button(.globalSave, systemImage: canSaveToPhotos ? "square.and.arrow.down" : "folder") {
                save(fileURL)
            }
            Button(.chatAttachmentsShare, systemImage: "square.and.arrow.up") {
                shareItem = AttachmentFileItem(url: fileURL)
            }
            Button(role: .destructive) {
                Task { await service?.remove(attachment, account: owner) }
            } label: {
                Label(String(localized: "Chat.Attachments.deleteFromCache", defaultValue: "Delete from cache"), systemImage: "trash")
            }

        case .loading:
            Button(role: .destructive) {
                Task { await cancel() }
            } label: {
                Label(String(localized: "Chat.Attachments.cancelDownload", defaultValue: "Cancel download"), systemImage: "xmark.circle")
            }

        case .notLoaded, .failed:
            Button {
                Task { await fetch() }
            } label: {
                Label(String(localized: "Chat.Attachments.download", defaultValue: "Download"), systemImage: "arrow.down.circle")
            }
        }
    }

    var canSaveToPhotos: Bool {
        attachment.isImage || attachment.isVideo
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

    /// Pictures and videos go to the Photos library; anything else through
    /// the Files exporter (the share sheet has "Save to Files").
    func save(_ fileURL: URL) {
        if canSaveToPhotos {
            let isVideo = attachment.isVideo
            Task {
                do {
                    try await AttachmentPhotoSaver.save(fileURL, isVideo: isVideo)
                    withAnimation { savedNotice = true }
                    try? await Task.sleep(for: .seconds(2))
                    withAnimation { savedNotice = false }
                } catch {
                    errorMessage = error.localizedDescription
                }
            }
        } else {
            shareItem = AttachmentFileItem(url: fileURL)
        }
    }

    /// The file's state, then its changes: through the chat screen's one
    /// subscription (`AttachmentStateHub`), else a subscription of its own.
    func observe() async {
        guard let service else { return }
        let states = hub?.states(of: attachment.url)
        let current = await service.state(of: attachment, account: owner)
        state = current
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

// MARK: - Pieces

struct AttachmentProgressRing: View {
    let fraction: Double
    var size: CGFloat = 44
    var lineWidth: CGFloat = 4

    var body: some View {
        ZStack {
            Circle()
                .stroke(.white.opacity(0.35), lineWidth: lineWidth)
            if fraction > 0 {
                Circle()
                    .trim(from: 0, to: min(1, max(0, fraction)))
                    .stroke(.white, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            } else {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            }
            Image(systemName: "xmark")
                .font(.system(size: size * 0.3, weight: .bold))
                .foregroundStyle(.white)
                .opacity(fraction > 0 ? 1 : 0)
        }
        .frame(width: size, height: size)
        .padding(6)
        .background(.black.opacity(0.35), in: Circle())
    }
}

/// The files this chat is still sending, above the composer: a bar while
/// the upload runs, the reason and Retry / Remove once it failed. The row
/// itself arrives in the timeline when the backend has sent the share.
struct ChatPendingUploadsView: View {
    let uploads: [PendingUpload]
    let onRetry: (PendingUpload) -> Void
    let onDismiss: (PendingUpload) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
            ForEach(uploads) { upload in
                HStack(spacing: SharedStyle.Space.x12) {
                    Image(systemName: upload.error == nil ? "arrow.up.circle" : "exclamationmark.circle")
                        .foregroundStyle(upload.error == nil ? SharedStyle.Colors.Text.sub : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(upload.name)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let error = upload.error {
                            Text(error)
                                .font(SharedStyle.Fonts.caption)
                                .foregroundStyle(.red)
                                .lineLimit(2)
                        } else {
                            ProgressView(value: min(1, max(0, upload.fraction)))
                        }
                    }
                    Spacer(minLength: 0)
                    if upload.error != nil {
                        Button {
                            onRetry(upload)
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .accessibilityLabel(String(localized: "Chat.attachments.upload.retry", defaultValue: "Retry"))
                    }
                    Button {
                        onDismiss(upload)
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .accessibilityLabel(String(localized: "Chat.attachments.upload.remove", defaultValue: "Remove"))
                }
                .buttonStyle(.borderless)
            }
        }
    }
}

/// The system share sheet over file URLs.
struct AttachmentShareSheet: UIViewControllerRepresentable {
    let items: [URL]

    func makeUIViewController(context _: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_: UIActivityViewController, context _: Context) {}
}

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
        if mediaType.hasPrefix("image/") { return "photo.fill" }
        if mediaType.hasPrefix("video/") { return "video.fill" }
        if mediaType.hasPrefix("audio/") { return "waveform" }
        if mediaType == "application/pdf" { return "doc.richtext.fill" }
        if mediaType.hasPrefix("text/") { return "doc.text.fill" }
        if mediaType.contains("zip") || mediaType.contains("compressed") { return "doc.zipper" }
        return "doc.fill"
    }
}

/// A file URL as a sheet item.
struct AttachmentFileItem: Identifiable, Equatable, Sendable {
    let url: URL

    var id: String { url.absoluteString }
}

extension EnvironmentValues {
    /// the open chat, for a picture's Show in Chat
    @Entry var chatForGoto: ChatViewModel?
}

private final class MediaFrame {
    var rect: CGRect = .zero
}
