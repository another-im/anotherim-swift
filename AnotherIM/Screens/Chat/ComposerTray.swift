import Combine
import ImageIO
import SwiftUI
import UIKit

/// The files queued over one chat's composer, waiting for Send (anotherim-js
/// state/drafts.ts, `Draft.tray`, and views/composer.ts's `#tray`): a pick,
/// a paste or a drop puts them here, nothing is uploaded yet; Send takes
/// them with the field's words as their caption, and the upload starts
/// then (`ChatViewModel.sendTray`). Kept per chat for the session
/// (`ComposerTrays`), so leaving a chat and coming back finds them, as
/// the draft is.
@MainActor
final class ComposerTray: ObservableObject {
    /// In the order they were picked.
    @Published private(set) var items: [PickedAttachment] = []

    var isEmpty: Bool {
        items.isEmpty
    }

    /// Queue files after those already here, as many as `limit` lets in
    /// all; files the chat does not take (`allowsFiles` off: pictures
    /// only) and those over the limit are left out. Returns what went in.
    @discardableResult
    func add(_ picked: [PickedAttachment], allowsFiles: Bool = true, limit: Int = .max) -> [PickedAttachment] {
        let allowed = picked.filter { allowsFiles || $0.isImage }
        let taken = Array(allowed.prefix(max(0, limit - items.count)))
        for item in picked where !taken.contains(item) {
            Self.discard(item)
        }
        items.append(contentsOf: taken)
        return taken
    }

    /// Its cross: out of the tray, and the app's own copy of it deleted.
    func remove(id: String) {
        guard let at = items.firstIndex(where: { $0.id == id }) else { return }
        Self.discard(items.remove(at: at))
    }

    /// Everything, for Send: the tray is empty after.
    func take() -> [PickedAttachment] {
        defer { items = [] }
        return items
    }

    private static func discard(_ item: PickedAttachment) {
        if item.temporary, let url = item.fileURL {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// Whether Send does anything (drafts.ts `canSend`, composer.ts
    /// `composerAction`): words, or files in the tray -- but an edit is
    /// words alone, the tray does not go with it.
    nonisolated static func canSend(words: String, trayCount: Int, editing: Bool) -> Bool {
        !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (trayCount > 0 && !editing)
    }

    /// What Send makes of the field and the tray (drafts.ts `send`).
    struct Outgoing: Equatable {
        /// The files, the caption on the one when it is one file.
        var files: [PickedAttachment]
        /// One message for them all, its caption under it.
        var isAlbum: Bool
        /// The album's caption.
        var caption: String?
        /// Words that go as a message of their own: a reply's.
        var words: String?
    }

    /// Two files or more go as one album with the words as its caption,
    /// one file as a file with them as its caption, as anotherim-js does.
    /// With a reply up the words go as the reply, and the files without
    /// them: a file is sent here with no reply (AttachmentService), where
    /// anotherim-js puts the reply on the file.
    nonisolated static func outgoing(words: String, items: [PickedAttachment], replying: Bool) -> Outgoing {
        let body = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let caption = body.isEmpty || replying ? nil : body
        let reply = body.isEmpty || !replying ? nil : body
        let isAlbum = items.count >= 2
        let files = isAlbum ? items.map { $0.captioned(nil) } : items.map { $0.captioned(caption) }
        return Outgoing(files: files, isAlbum: isAlbum, caption: isAlbum ? caption : nil, words: reply)
    }
}

/// The trays of every chat, for the session (drafts.ts keeps them by
/// account and chat): a chat's screen is made anew each time it opens.
@MainActor
final class ComposerTrays {
    private var trays: [String: ComposerTray] = [:]

    func tray(account: BareJID, chat: String) -> ComposerTray {
        let key = "\(account.rawValue)\n\(chat)"
        if let tray = trays[key] { return tray }
        let tray = ComposerTray()
        trays[key] = tray
        return tray
    }
}

extension PickedAttachment {
    /// The same file with these words as its caption, or none.
    func captioned(_ caption: String?) -> PickedAttachment {
        PickedAttachment(
            id: id,
            source: source,
            name: name,
            mime: mime,
            size: size,
            caption: caption,
            voiceDurationMilliseconds: voiceDurationMilliseconds,
            temporary: temporary
        )
    }
}

/// The tray over the field (composer.ts `.tray`, `.tile`): a row of
/// 68-point tiles, a picture's own, any other file an icon and its name,
/// each with a cross in its corner; scrolled sideways when they are many.
struct ComposerTrayView: View {
    @ObservedObject var tray: ComposerTray

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SharedStyle.Spacing.small) {
                ForEach(tray.items) { item in
                    ComposerTrayTile(item: item) { tray.remove(id: item.id) }
                }
            }
        }
        .padding(.bottom, SharedStyle.Padding.small)
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}

private struct ComposerTrayTile: View {
    let item: PickedAttachment
    let onRemove: () -> Void
    @State private var thumbnail: UIImage?

    private static let side: CGFloat = 68

    var body: some View {
        ZStack(alignment: .topTrailing) {
            content
                .frame(width: Self.side, height: Self.side)
                .background(SharedStyle.Colors.Elements.inactive.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.medium))
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
                    .frame(width: 22, height: 22)
                    .background(SharedStyle.Colors.Background.light, in: Circle())
                    .shadow(radius: 1)
            }
            .buttonStyle(.plain)
            .padding(2)
            .accessibilityLabel(String(localized: "Chat.tray.remove", defaultValue: "Remove \(item.name)"))
        }
        .help(item.name)
        .task(id: item.id) {
            guard item.isImage else { return }
            let source = item.source
            let pixels = Int(Self.side * 3)
            thumbnail = await Task.detached(priority: .userInitiated) {
                Self.thumbnail(source, pixels: pixels)
            }.value
        }
    }

    @ViewBuilder
    private var content: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
                .accessibilityLabel(item.name)
        } else {
            VStack(spacing: 2) {
                Image(systemName: "paperclip")
                    .font(.system(size: 18))
                Text(item.name)
                    .font(.caption2)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .padding(4)
        }
    }

    /// Decoded to the tile's size and no more: a pasted photo may be 6000 by 4000.
    nonisolated private static func thumbnail(_ source: PickedAttachment.Source, pixels: Int) -> UIImage? {
        let image: CGImageSource? = switch source {
        case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil)
        case .data(let data): CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let image,
              let cgImage = CGImageSourceCreateThumbnailAtIndex(image, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixels
              ] as CFDictionary)
        else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
