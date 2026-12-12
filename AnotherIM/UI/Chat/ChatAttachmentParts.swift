import SwiftUI
import UIKit

// MARK: - Stickers

/// A sticker (XEP-0449) as anotherim-js draws one: the picture alone, at most 192 a side in its own proportions;
/// until it is here a dim square with the load or the progress; one that moves is never fetched, its emoji stands
/// for it. A tap on one in hand opens its pack.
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

    private var size: CGSize {
        Self.size(of: image, attachment: attachment)
    }

    /// reserved from whichever size is known, so the row does not jump when the picture lands
    static func size(of image: UIImage?, attachment: TackyAttachment) -> CGSize {
        let known: CGSize? = image.map(\.size) ?? attachment.declaredAspectRatio.map { CGSize(width: $0, height: 1) }
        guard let known, known.width > 0, known.height > 0 else { return CGSize(width: 160, height: 160) }
        let scale = side / max(known.width, known.height)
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

// MARK: - Acts and words

/// A file's acts by its state, for the message menu and a contact's files: once here Open, Save (a picture or a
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
