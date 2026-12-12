import ImageIO
import SwiftUI
import UIKit

/// The files waiting over the field for Send, on the field's column (style guide 4в6): a row of tiles, a picture
/// its own, any other file its glyph and name, each with its cross and its upload over it (the ring while it goes,
/// the retry when it failed); sideways when they are many.
struct ComposerTrayView: View {
    @ObservedObject var tray: ComposerTray

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: SharedStyle.Space.x6) {
                ForEach(tray.items) { item in
                    ChatTrayTile(
                        item: item,
                        upload: tray.uploads[item.id],
                        onRetry: { tray.retry(id: item.id) },
                        onRemove: { tray.remove(id: item.id) }
                    )
                }
            }
            .padding(.vertical, SharedStyle.Space.x2)
        }
        .scrollClipDisabled()
    }
}

private struct ChatTrayTile: View {
    let item: PickedAttachment
    let upload: ComposerTray.Upload?
    let onRetry: () -> Void
    let onRemove: () -> Void

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 64
    @State private var thumbnail: UIImage?

    var body: some View {
        content
            .frame(width: side, height: side)
            .background(Color(.secondarySystemFill))
            .overlay { uploadOverlay }
            .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
            .overlay(alignment: .topTrailing) { cross }
            .help(item.name)
            .task(id: item.id) {
                guard item.isImage else { return }
                let source = item.source
                let pixels = Int(side * 3)
                thumbnail = await Task.detached(priority: .userInitiated) { Self.thumbnail(source, pixels: pixels) }.value
            }
    }

    /// the cross in the corner; its finger's square reaches past the tile
    private var cross: some View {
        Button(action: onRemove) {
            Image(systemName: "xmark")
                .font(SharedStyle.Fonts.caption2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: SharedStyle.Size.badge + SharedStyle.Space.x2, height: SharedStyle.Size.badge + SharedStyle.Space.x2)
                .background(.black.opacity(SharedStyle.Dim.overMedia), in: Circle())
                .padding(SharedStyle.Space.x2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Chat.tray.remove", defaultValue: "Remove \(item.name)"))
    }

    @ViewBuilder private var uploadOverlay: some View {
        switch upload {
        case .uploading(let fraction):
            AttachmentProgressRing(fraction: fraction, size: side * 0.4, lineWidth: 2)
                .accessibilityElement()
                .accessibilityLabel(String(localized: "Chat.tray.uploading", defaultValue: "Uploading \(item.name)"))

        case .failed(let error):
            Button(action: onRetry) {
                ChatMediaRound(systemImage: "arrow.clockwise")
                    .scaleEffect(side * 0.4 / SharedStyle.Size.floatingButton)
            }
            .buttonStyle(.plain)
            .help(error)
            .accessibilityLabel(String(localized: "Chat.tray.retry", defaultValue: "Upload \(item.name) again"))
            .accessibilityHint(error)

        case .uploaded, nil:
            EmptyView()
        }
    }

    @ViewBuilder private var content: some View {
        if let thumbnail {
            Image(uiImage: thumbnail)
                .resizable()
                .scaledToFill()
                .accessibilityLabel(item.name)
        } else {
            VStack(spacing: SharedStyle.Space.x2) {
                Image(systemName: AttachmentFormatting.iconName(mediaType: item.mime))
                    .font(SharedStyle.Fonts.title3)
                Text(item.name)
                    .font(SharedStyle.Fonts.caption2)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .padding(SharedStyle.Space.x4)
        }
    }

    /// decoded to the tile's size and no more: a pasted photo may be 6000 by 4000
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
