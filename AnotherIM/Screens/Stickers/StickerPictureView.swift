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
    /// Taps on the download glyph; each asks again, as the reader's own.
    @State private var taps = 0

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
                    failed = false
                    taps += 1
                } label: {
                    placeholder.overlay {
                        Image(systemName: "arrow.down.circle")
                            .font(SharedStyle.Fonts.glyph)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Chat.Attachments.tapToLoad", defaultValue: "Tap to load"))
            } else {
                placeholder
            }
        }
        // The view's own task: a cell scrolled away cancels its ask, and
        // `StickerPictures` the download once no cell waits on it.
        .task(id: Load(url: url, taps: taps)) {
            guard image == nil, StickerRules.isStill(mime: mime, url: url) else { return }
            await fetch(automatic: taps == 0)
        }
        .accessibilityLabel(name.isEmpty ? String(localized: "Stickers.sticker", defaultValue: "Sticker") : name)
    }

    private var placeholder: some View {
        RoundedRectangle(cornerRadius: SharedStyle.CornerRadius.default)
            .fill(SharedStyle.Colors.Elements.inactive.opacity(0.12))
    }

    private struct Load: Hashable {
        let url: String
        let taps: Int
    }

    private func fetch(automatic: Bool) async {
        let got = await pictures.image(url: url, from: from, automatic: automatic)
        guard !Task.isCancelled else { return }
        image = got
        failed = got == nil
    }
}
