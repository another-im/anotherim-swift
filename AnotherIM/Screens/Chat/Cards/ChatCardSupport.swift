import SwiftfulRouting
import SwiftUI
import UIKit

/// What a card in a row asks of the chat screen (anotherim-js
/// `state/content.ts`, `CardAction`): open a chat with the shared contact,
/// open Add contact with the address typed in, copy a text. Put into the
/// environment by `ChatScreen`, so the row's own parameters stay as they
/// are; a row drawn elsewhere (a test, a preview) gets the copy alone.
struct ChatCardActions {
    /// Message: the chat with that JID, opened; nothing is added to the roster.
    var openChat: @MainActor (BareJID) -> Void = { _ in }
    /// Add contact: the sheet with the address and the card's name typed in.
    /// Nothing is added without the reader's tap there.
    var addContact: @MainActor (_ address: String, _ name: String) -> Void = { _, _ in }
    /// Copy, and say so.
    var copy: @MainActor (String) -> Void = { text in
        UIPasteboard.general.setPrivateString(text)
    }

    /// The chat screen's: a chat pushed over it, Add contact as the
    /// Contacts tab presents it, a toast for what was copied.
    @MainActor
    static func chat(router: AnyRouter, env: AppEnvironment, owner: BareJID) -> ChatCardActions {
        ChatCardActions(
            openChat: { jid in
                router.showScreen(.push) { _ in
                    ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: owner, peer: jid))
                }
            },
            addContact: { address, name in
                let model = AddContactViewModel(appEnv: env)
                model.ownerCredentials = owner
                model.contactJID = address
                model.contactName = name
                router.showScreen(.fullScreenCover) { _ in
                    AddContactScreen(viewModel: model) { selfChat in
                        router.showScreen(.push) { _ in
                            ChatScreen(viewModel: ChatViewModel(appEnv: env, owner: selfChat, peer: selfChat))
                        }
                    }
                }
            },
            copy: { text in
                UIPasteboard.general.setPrivateString(text)
                router.showStatusToast(.normal(
                    iconName: "document.on.document",
                    title: String(localized: "Chat.card.copied", defaultValue: "Copied")
                ))
            }
        )
    }
}

extension EnvironmentValues {
    @Entry var chatCardActions = ChatCardActions()
    /// The composer's link preview offer, when the chat has one (`ChatViewModel.linkPreviews`).
    @Entry var composerLinkPreviews: ComposerLinkPreviews?
}

/// The words for a place and its coordinates (anotherim-js
/// `state/content.ts`, `views/rows/location-card.ts`).
enum ChatLocationText {
    /// Degrees to six places (about 10 cm), as a geo: URI writes them.
    static func degrees(_ value: Double) -> String {
        // Fixed notation in the POSIX locale, the trailing zeros dropped:
        // "52.5163", never "52.516300", "52,5163" or "1e-06".
        var text = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text == "-0" ? "0" : text
    }

    /// Coordinates for the card and the clipboard: "52.5163, 13.3777".
    static func coordinates(_ location: TackyLocation) -> String? {
        guard let lat = location.latitude, let lon = location.longitude else { return nil }
        return "\(degrees(lat)), \(degrees(lon))"
    }

    /// Where "Open in maps" goes: Apple Maps, which iOS opens in the Maps
    /// app, pinned at the coordinates and labelled with the place's name.
    /// The web client opens OpenStreetMap's page, the Android one a geo:
    /// URI; neither draws a map in the app, and neither does this one: a
    /// tile fetched for the card would tell its server which place was
    /// shared.
    static func mapsURL(_ location: TackyLocation) -> URL? {
        guard let lat = location.latitude, let lon = location.longitude else { return nil }
        var components = URLComponents(string: "https://maps.apple.com/")
        let point = "\(degrees(lat)),\(degrees(lon))"
        components?.queryItems = [
            URLQueryItem(name: "ll", value: point),
            URLQueryItem(name: "q", value: location.name.isEmpty ? point : location.name)
        ]
        return components?.url
    }

    /// The card's headline: the place's name, else "Live location" or "Location".
    static func title(_ location: TackyLocation) -> String {
        if !location.name.isEmpty { return location.name }
        return location.isLive ? liveLocationWord : locationWord
    }

    /// "52.5163, 13.3777 · within 15 m", or `nil` with no coordinates.
    static func coordinatesLine(_ location: TackyLocation) -> String? {
        guard let point = coordinates(location) else { return nil }
        guard location.accuracy >= 1 else { return point }
        let metres = Int(location.accuracy.rounded())
        return "\(point) · " + String(localized: "Chat.card.location.within", defaultValue: "within \(metres) m")
    }

    /// A live location's line: "Live until 18:00 · updated 14:02 · heading
    /// 90°", "Live location ended" once stopped or past its end, `nil` for
    /// a still place (location-card.ts `liveLine`). `updated` is when it
    /// last moved: its moves arrive as corrections of the row.
    @MainActor
    static func liveLine(_ location: TackyLocation, updated: Date, now: Date = Date()) -> String? {
        guard location.isLive else { return nil }
        if location.liveEnded(now: now) {
            return String(localized: "Chat.card.location.liveEnded", defaultValue: "Live location ended")
        }
        let until = ChatDateFormatting.timeOfDayFormatter.string(from: dateFromMicroseconds(location.liveUntil))
        let moved = ChatDateFormatting.timeOfDayFormatter.string(from: updated)
        var parts = [
            String(localized: "Chat.card.location.liveUntil", defaultValue: "Live until \(until)"),
            String(localized: "Chat.card.location.updated", defaultValue: "updated \(moved)")
        ]
        if let heading = location.heading {
            parts.append(String(localized: "Chat.card.location.heading", defaultValue: "heading \(heading)°"))
        }
        return parts.joined(separator: " · ")
    }

    static var locationWord: String {
        String(localized: "Chat.card.location", defaultValue: "Location")
    }

    static var liveLocationWord: String {
        String(localized: "Chat.card.location.live", defaultValue: "Live location")
    }

    static var contactWord: String {
        String(localized: "Chat.card.contact", defaultValue: "Contact")
    }
}

/// What a card row reads as in a line of words, the chat list's last line
/// (anotherim-js `protocol/model.ts`, `cardPreview`): "Location: the
/// name", "Live location: the name", "Contact: the name"; `nil` for a row
/// that is no card.
enum ChatCardPreview {
    static func text(for message: TackyMessage) -> String? {
        if let location = message.location {
            let name = [location.name, location.address, location.text].first { !$0.isEmpty } ?? ""
            if location.isLive, !location.liveStopped {
                return name.isEmpty
                    ? ChatLocationText.liveLocationWord
                    : String(localized: "ChatsList.preview.liveLocation", defaultValue: "Live location: \(name)")
            }
            return name.isEmpty
                ? ChatLocationText.locationWord
                : String(localized: "ChatsList.preview.location", defaultValue: "Location: \(name)")
        }
        if let card = message.contactCard {
            guard let name = card.displayName else { return ChatLocationText.contactWord }
            return String(localized: "ChatsList.preview.contact", defaultValue: "Contact: \(name)")
        }
        return nil
    }
}

/// The pictures of link previews, decoded once each from the `data:` URI
/// the message carried (nothing is fetched) and scaled down to what a card
/// draws: a row is configured again and again while the chat scrolls, and
/// decoding a picture each time would cost the scroll. The decode happens
/// where the row is read off the wire (`LinkPreviewRules.preview`, off the
/// main thread), so a card's body finds it ready; keyed by the address and
/// the URI's length, never the URI itself (up to 64 KB, copied and compared
/// at each lookup). NSCache is safe from any thread.
enum LinkPreviewImageCache {
    /// What a card draws at most, on the longer side.
    static let cardPixels = 180

    // NSCache locks inside: safe to share across threads.
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 128
        return cache
    }()

    private static func key(_ preview: TackyLinkPreview, pixels: Int) -> NSString {
        "\(pixels)|\(preview.image.utf8.count)|\(preview.url)" as NSString
    }

    /// The picture at most `pixels` on its longer side, or `nil` when the
    /// preview has no allowed picture; decoded here only when it was not
    /// ahead (evicted, or another size).
    static func image(_ preview: TackyLinkPreview, pixels: Int = cardPixels) -> UIImage? {
        guard !preview.image.isEmpty else { return nil }
        return cached(preview, pixels: pixels) ?? prepare(preview, pixels: pixels)
    }

    /// The picture if it was decoded already.
    static func cached(_ preview: TackyLinkPreview, pixels: Int = cardPixels) -> UIImage? {
        cache.object(forKey: key(preview, pixels: pixels))
    }

    /// Decode the picture into the cache, ahead of any card.
    @discardableResult
    static func prepare(_ preview: TackyLinkPreview, pixels: Int = cardPixels) -> UIImage? {
        guard !preview.image.isEmpty,
              let data = LinkPreviewRules.imageData(preview.image),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: pixels
              ] as CFDictionary)
        else { return nil }
        let image = UIImage(cgImage: thumb)
        cache.setObject(image, forKey: key(preview, pixels: pixels))
        return image
    }
}

/// The look the cards share inside a bubble: a glyph or picture beside a
/// headline and lines of detail, and a row of small actions under them.
struct ChatCardActionButton: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(SharedStyle.Fonts.body4)
                .lineLimit(1)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tint(SharedStyle.Colors.Elements.active)
    }
}

/// Up to three actions side by side, or under each other where the bubble
/// is too narrow for them in a row. Either way the height follows from the
/// width alone, so the list measures the row once.
struct ChatCardActionRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                content()
            }
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
                content()
            }
        }
    }
}
