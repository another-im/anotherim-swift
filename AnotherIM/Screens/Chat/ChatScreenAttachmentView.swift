import AVFoundation
import Photos
import QuickLook
import SwiftUI
import UIKit

/// One attachment inside a message bubble: a picture or a video with the
/// sender's thumbnail until the file is here, a voice note with a player, a
/// sticker as a bare picture, anything else as a file row. Taps load, cancel
/// or open; a long press offers Save, Share and Delete from cache. The state
/// comes from `AttachmentService` and follows its event stream.
struct AttachmentBubbleView: View {
    let attachment: TackyAttachment
    let message: TackyMessage
    let owner: BareJID
    let chat: BareJID

    @EnvironmentObject private var env: AppEnvironment
    @State private var state: AttachmentState = .notLoaded
    @State private var preview: UIImage?
    @State private var viewerItem: AttachmentFileItem?
    @State private var shareItem: AttachmentFileItem?
    @State private var savedNotice = false
    @State private var errorMessage: String?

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
            .sheet(item: $viewerItem) { item in
                AttachmentQuickLookView(url: item.url)
                    .ignoresSafeArea()
            }
            .sheet(item: $shareItem) { item in
                AttachmentShareSheet(items: [item.url])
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
                        .font(SharedStyle.Fonts.body3)
                        .foregroundStyle(.white)
                        .padding(.horizontal, SharedStyle.Padding.medium)
                        .padding(.vertical, SharedStyle.Padding.small)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(.bottom, SharedStyle.Padding.small)
                        .transition(.opacity)
                }
            }
    }

    @ViewBuilder
    private var content: some View {
        if attachment.isSticker {
            stickerView
        } else if attachment.isVoiceNote {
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

    var stickerView: some View {
        Button(action: primaryAction) {
            ZStack {
                if let image = preview ?? thumbImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                } else {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 48))
                        .foregroundStyle(SharedStyle.Colors.Elements.inactive)
                }
                if case .loading(let fraction) = state {
                    AttachmentProgressRing(fraction: fraction)
                }
            }
            .frame(width: 160, height: 160)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(attachment.name.isEmpty ? String(localized: .chatMessageReplyAttachment) : attachment.name)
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
                    VStack(spacing: SharedStyle.Spacing.small) {
                        Image(systemName: attachment.isVideo ? "video.fill" : "photo.fill")
                            .font(.largeTitle)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                        if !attachment.name.isEmpty {
                            Text(attachment.name)
                                .font(SharedStyle.Fonts.body3)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                                .lineLimit(2)
                                .truncationMode(.middle)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, SharedStyle.Padding.small)
                        }
                    }
                }

                mediaOverlay
            }
            .frame(width: mediaSize.width, height: mediaSize.height)
            .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
            .contentShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default))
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
                    .font(.title2)
                Text(String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load"))
                    .font(SharedStyle.Fonts.sub1)
                if attachment.size > 0 {
                    Text(AttachmentFormatting.byteCount(attachment.size))
                        .font(SharedStyle.Fonts.sub1)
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
                    .font(.title2)
                    .foregroundStyle(SharedStyle.Colors.Status.red)
                Text(String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed"))
                    .font(SharedStyle.Fonts.sub1)
                Text(String(localized: .globalRetry))
                    .font(SharedStyle.Fonts.sub1)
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
                            .font(SharedStyle.Fonts.sub1)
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

    /// The picture's own shape within the media box: as wide as it may be,
    /// narrower when that would make it too tall. A fixed size, so the
    /// bubble around it holds the picture and nothing more (on the Mac a
    /// wide screenshot sat in a tall empty bubble).
    var mediaSize: CGSize {
        let ratio = max(mediaAspectRatio, 0.01)
        let width = min(Self.mediaMaximumWidth, Self.mediaMaximumHeight * ratio)
        return CGSize(width: width.rounded(), height: (width / ratio).rounded())
    }

    var mediaAspectRatio: CGFloat {
        if let preview, preview.size.height > 0 {
            return preview.size.width / preview.size.height
        }
        if let thumb = thumbImage, thumb.size.height > 0 {
            return thumb.size.width / thumb.size.height
        }
        return attachment.declaredAspectRatio ?? 4.0 / 3.0
    }

    var thumbImage: UIImage? {
        guard let data = attachment.thumbData else { return nil }
        return UIImage(data: data)
    }
}

// MARK: - Files
private extension AttachmentBubbleView {
    var fileRow: some View {
        Button(action: primaryAction) {
            HStack(spacing: SharedStyle.Spacing.default) {
                ZStack {
                    RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
                        .fill(SharedStyle.Colors.Elements.inactive.opacity(0.14))
                        .frame(width: 44, height: 44)
                    switch state {
                    case .loading(let fraction):
                        AttachmentProgressRing(fraction: fraction, size: 28, lineWidth: 3)

                    default:
                        Image(systemName: AttachmentFormatting.iconName(mediaType: AttachmentNaming.mediaType(for: attachment)))
                            .font(.title2)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                    }
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(AttachmentNaming.displayName(for: attachment))
                        .font(SharedStyle.Fonts.body2semibold)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(fileSubtitle)
                        .font(SharedStyle.Fonts.body3)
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
            viewerItem = AttachmentFileItem(url: fileURL)
        }
    }

    @ViewBuilder
    var menu: some View {
        switch state {
        case .loaded(let fileURL, _):
            Button(.chatAttachmentsOpen, systemImage: "eye") {
                viewerItem = AttachmentFileItem(url: fileURL)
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

    func observe() async {
        guard let service else { return }
        let current = await service.state(of: attachment, account: owner)
        state = current
        loadPreview(for: current)
        let events = await service.events()
        for await event in events {
            guard !Task.isCancelled else { return }
            guard !event.isUpload, event.account == owner, event.url == attachment.url else { continue }
            state = event.state
        }
    }

    func loadPreview(for state: AttachmentState) {
        guard case .loaded(let fileURL, let previewURL) = state else {
            preview = nil
            return
        }
        guard attachment.isImage || attachment.isVideo || attachment.isSticker else { return }
        let source = previewURL ?? (attachment.isVideo ? nil : fileURL)
        guard let source else { return }
        Task {
            let image = await Task.detached(priority: .userInitiated) {
                UIImage(contentsOfFile: source.path)?.preparingForDisplay()
            }.value
            preview = image
        }
    }
}

// MARK: - Voice notes

/// Play/pause, a position bar and m:ss for a voice note; loads it first when
/// the file is not here.
struct AttachmentVoiceNoteView: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    let onLoad: () -> Void
    let onCancel: () -> Void

    @StateObject private var player = AttachmentVoicePlayer()

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            Button(action: toggle) {
                ZStack {
                    Circle()
                        .fill(SharedStyle.Colors.Elements.active)
                        .frame(width: 40, height: 40)
                    switch state {
                    case .loading(let fraction):
                        AttachmentProgressRing(fraction: fraction, size: 26, lineWidth: 3)

                    case .failed:
                        Image(systemName: "exclamationmark")
                            .foregroundStyle(.white)

                    default:
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause" : "Play")

            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progressFraction)
                    .progressViewStyle(.linear)
                    .tint(SharedStyle.Colors.Elements.active)
                HStack {
                    Text(positionText)
                        .font(SharedStyle.Fonts.sub1)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    if case .failed = state {
                        Text(String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed"))
                            .font(SharedStyle.Fonts.sub1)
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    } else if case .notLoaded = state, attachment.size > 0 {
                        Text(AttachmentFormatting.byteCount(attachment.size))
                            .font(SharedStyle.Fonts.sub1)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
            }
            .frame(minWidth: 140)
        }
        .padding(.vertical, 4)
        .frame(maxWidth: 240)
        .onChange(of: state) { _, newState in
            if case .loaded(let fileURL, _) = newState, player.pendingPlay {
                player.play(fileURL)
            }
        }
        .onDisappear {
            player.stop()
        }
    }

    private var totalMilliseconds: Int64 {
        if player.durationMilliseconds > 0 { return player.durationMilliseconds }
        return attachment.durationMilliseconds
    }

    private var progressFraction: Double {
        guard totalMilliseconds > 0 else { return 0 }
        return min(1, max(0, Double(player.positionMilliseconds) / Double(totalMilliseconds)))
    }

    private var positionText: String {
        let position = AttachmentFormatting.duration(milliseconds: player.positionMilliseconds)
        let total = AttachmentFormatting.duration(milliseconds: totalMilliseconds)
        return player.isPlaying || player.positionMilliseconds > 0 ? "\(position) / \(total)" : total
    }

    private func toggle() {
        switch state {
        case .loaded(let fileURL, _):
            if player.isPlaying {
                player.pause()
            } else {
                player.play(fileURL)
            }

        case .loading:
            player.pendingPlay = false
            onCancel()

        case .notLoaded, .failed:
            player.pendingPlay = true
            onLoad()
        }
    }
}

/// `AVAudioPlayer` behind an observable, on the main actor.
@MainActor
final class AttachmentVoicePlayer: NSObject, ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var positionMilliseconds: Int64 = 0
    @Published private(set) var durationMilliseconds: Int64 = 0
    /// Play as soon as the file is loaded.
    var pendingPlay = false

    private var player: AVAudioPlayer?
    private var ticker: Task<Void, Never>?

    func play(_ fileURL: URL) {
        pendingPlay = false
        if player?.url != fileURL {
            stop()
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
                try AVAudioSession.sharedInstance().setActive(true)
                let player = try AVAudioPlayer(contentsOf: fileURL)
                player.delegate = self
                player.prepareToPlay()
                self.player = player
                durationMilliseconds = Int64(player.duration * 1000)
            } catch {
                return
            }
        }
        guard let player else { return }
        player.play()
        isPlaying = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, let player = self.player else { return }
                self.positionMilliseconds = Int64(player.currentTime * 1000)
            }
        }
    }

    func pause() {
        player?.pause()
        isPlaying = false
        ticker?.cancel()
        ticker = nil
    }

    func stop() {
        player?.stop()
        player = nil
        isPlaying = false
        positionMilliseconds = 0
        ticker?.cancel()
        ticker = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

extension AttachmentVoicePlayer: AVAudioPlayerDelegate {
    nonisolated func audioPlayerDidFinishPlaying(_: AVAudioPlayer, successfully _: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.isPlaying = false
            self.positionMilliseconds = 0
            self.ticker?.cancel()
            self.ticker = nil
            self.player?.currentTime = 0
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
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.small) {
            ForEach(uploads) { upload in
                HStack(spacing: SharedStyle.Spacing.default) {
                    Image(systemName: upload.error == nil ? "arrow.up.circle" : "exclamationmark.circle")
                        .foregroundStyle(upload.error == nil ? SharedStyle.Colors.Text.sub : .red)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(upload.name)
                            .font(SharedStyle.Fonts.body3)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let error = upload.error {
                            Text(error)
                                .font(.caption)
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

/// QuickLook over one file: pictures, videos, PDFs and documents.
struct AttachmentQuickLookView: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        controller.currentPreviewItemIndex = 0
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_: UINavigationController, context: Context) {
        context.coordinator.url = url
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in _: QLPreviewController) -> Int {
            1
        }

        func previewController(_: QLPreviewController, previewItemAt _: Int) -> any QLPreviewItem {
            url as NSURL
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
            throw XMPPError(.unsupported, String(localized: "Chat.Attachments.photosDenied", defaultValue: "Allow access to Photos in Settings to save."))
        }
        try await PHPhotoLibrary.shared().performChanges {
            if isVideo {
                PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: fileURL)
            } else {
                PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
            }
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
