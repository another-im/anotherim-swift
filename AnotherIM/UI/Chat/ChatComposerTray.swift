import ImageIO
import SwiftUI
import UIKit

/// The files waiting over the field for Send, on the field's column (style guide 4в6): a row of tiles, a picture
/// its own, any other file its glyph and name, each with its cross and its upload over it (the ring while it goes,
/// the retry when it failed); sideways when they are many.
struct ChatComposerTray: View {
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

/// The link's preview over the field (anotherim-js composer.ts `#linkChip`), on the banner's columns: the link
/// glyph over the paperclip, the host and what goes with the words over the field, Show preview and the cross
/// over Send. Nothing is fetched until Show preview; once read, the picture, the site and the title. Never while
/// editing: a correction carries no preview.
struct ChatComposerLinkPreview: View {
    @ObservedObject var model: ComposerLinkPreviews
    let column: CGFloat

    var body: some View {
        if let chip = model.chip {
            HStack(spacing: SharedStyle.Space.x6) {
                glyph(chip)
                    .frame(width: column)
                switch chip {
                case let .offer(_, host, loading):
                    KitStripQuote(title: host, text: String(localized: "Chat.linkPreview.offer", defaultValue: "A preview goes with the link when you send it"))
                    if !loading {
                        Button(String(localized: "Chat.linkPreview.show", defaultValue: "Show preview")) { model.show() }
                            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                            .buttonStyle(.plain)
                            .frame(minHeight: column)
                    }

                case let .preview(preview):
                    if let image = LinkPreviewImageCache.image(preview) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: column * 0.8, height: column * 0.8)
                            .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
                            .accessibilityHidden(true)
                    }
                    KitStripQuote(title: preview.site.isEmpty ? preview.host : preview.site, text: [preview.title, preview.summary].first { !$0.isEmpty } ?? preview.url)
                }
                Button { model.dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(SharedStyle.Fonts.body.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Elements.active)
                        .frame(width: column, height: column)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.linkPreview.remove", defaultValue: "Remove link preview"))
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    @ViewBuilder private func glyph(_ chip: ComposerLinkPreviews.Chip) -> some View {
        if case .offer(_, _, true) = chip {
            ProgressView()
                .accessibilityLabel(String(localized: "Chat.linkPreview.loading", defaultValue: "Loading…"))
        } else {
            Image(systemName: "link")
                .font(SharedStyle.Fonts.body)
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .accessibilityHidden(true)
        }
    }
}
