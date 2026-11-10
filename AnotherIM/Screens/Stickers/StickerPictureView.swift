import SwiftUI
import UIKit

/// A sticker's picture in a cell of the picker or a pack sheet, fitted to
/// the space it is given: the decoded image once here (`StickerPictures`),
/// a dim square meanwhile, and a download glyph where the autofetch rule
/// held it back or it failed -- a tap then loads it as the reader's own ask
/// (anotherim-js sticker-pack-sheet.ts `stickerPicture`). A sticker that
/// moves is never fetched: its text (an emoji most often) stands for it.
struct StickerPictureView: View {
    let url: String
    let mime: String
    let name: String
    let pictures: StickerPictures
    /// `""` for the reader's own pictures; else whose they are (the pack's owner).
    var from = ""

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image = image ?? StickerPictures.cached(url) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
            } else if !StickerRules.isStill(mime: mime, url: url) {
                Text(name)
                    .font(.system(size: 34))
                    .minimumScaleFactor(0.4)
                    .lineLimit(1)
            } else if failed {
                Button {
                    load(automatic: false)
                } label: {
                    placeholder.overlay {
                        Image(systemName: "arrow.down.circle")
                            .font(SharedStyle.Fonts.icon)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load"))
            } else {
                placeholder
            }
        }
        .task(id: url) {
            guard image == nil, StickerRules.isStill(mime: mime, url: url) else { return }
            await fetch(automatic: true)
        }
        .accessibilityLabel(name.isEmpty ? String(localized: "Stickers.sticker", defaultValue: "Sticker") : name)
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
            .fill(SharedStyle.Colors.Elements.inactive.opacity(0.12))
    }

    private func load(automatic: Bool) {
        failed = false
        Task { await fetch(automatic: automatic) }
    }

    private func fetch(automatic: Bool) async {
        let got = await pictures.image(url: url, from: from, automatic: automatic)
        image = got
        failed = got == nil
    }
}
