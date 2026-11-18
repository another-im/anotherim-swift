import SwiftUI

/// A link's preview under the words of a message (XEP-0511 Link Metadata,
/// libtacky 1.1.6), as anotherim-js `views/rows/link-card.ts` draws it: the
/// link's host, the page's title, two lines of its description and the
/// thumbnail, as the SENDER's client attached them. The headline is the
/// host of the address itself, never the sender's `site` text. Nothing is
/// fetched: the picture is only the `data:` URI the message carried, so
/// showing a preview tells no site that it was read. A tap opens the link,
/// which is one of the body's own (`LinkPreviewRules.shown`).
///
/// Every line has a limit and the picture a fixed frame, so the card's
/// height follows from the width alone.
struct ChatLinkPreviewCard: View {
    @Environment(\.openURL) private var openURL

    let preview: TackyLinkPreview
    let accent: Color

    var body: some View {
        Button {
            if let url = URL(string: preview.url) { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: SharedStyle.Spacing.halfBig) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(preview.host)
                        .font(SharedStyle.Fonts.caption)
                        .fontWeight(.semibold)
                        .foregroundStyle(accent)
                        .lineLimit(1)
                    if !preview.title.isEmpty {
                        Text(preview.title)
                            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(2)
                    }
                    if !preview.summary.isEmpty {
                        Text(preview.summary)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let image = LinkPreviewImageCache.image(preview) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 56, height: 56)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityHidden(true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, SharedStyle.Spacing.small)
            .padding(.leading, SharedStyle.Spacing.halfBig)
            .padding(.trailing, SharedStyle.Spacing.small)
            .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            .overlay(alignment: .leading) {
                UnevenRoundedRectangle(topLeadingRadius: 4, bottomLeadingRadius: 4)
                    .fill(accent)
                    .frame(width: 3)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(
            localized: "Chat.card.link.label",
            defaultValue: "Link preview: \(preview.title.isEmpty ? preview.host : preview.title)"
        ))
        .accessibilityHint(preview.url)
    }
}
