import SwiftUI

/// A shared place (XEP-0080, libtacky's content `location`), as anotherim-js
/// `views/rows/location-card.ts` draws it: the place's name and address
/// when the sender gave them, the coordinates and how near, and the
/// actions Open in maps, Copy coordinates and, for a venue with a page,
/// About the place. No map is drawn: a tile fetched for the card would
/// tell its server which place was shared.
///
/// A live location (https://ns.another.im/live-location/0) says until when it runs and
/// when it last moved, and "Live location ended" once it stopped or ran
/// out: a timeline redraws the line at the end, since no stop comes when
/// the sender's phone died. The line is one line whatever it says, so the
/// row's measured height holds.
struct ChatLocationCard: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.chatCardActions) private var actions

    let location: TackyLocation
    /// When the place last moved: the row's correction stamp, else its own.
    let updated: Date

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                Image(systemName: location.isLive ? "location.circle.fill" : "mappin.circle.fill")
                    .font(.system(size: 28))
                    .foregroundStyle(SharedStyle.Colors.Elements.active)
                    .frame(width: 32, height: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(ChatLocationText.title(location))
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(2)
                    if !location.place.isEmpty, location.place != location.name {
                        Text(location.place)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(3)
                    }
                    if let line = ChatLocationText.coordinatesLine(location) {
                        Text(line)
                            .font(SharedStyle.Fonts.caption)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                    if location.isLive {
                        liveLine
                    }
                }
            }
            if location.hasCoordinates {
                ChatCardActionRow {
                    ChatCardActionButton(
                        title: String(localized: "Chat.card.location.openInMaps", defaultValue: "Open in maps"),
                        systemImage: "map"
                    ) {
                        if let url = ChatLocationText.mapsURL(location) { openURL(url) }
                    }
                    ChatCardActionButton(
                        title: String(localized: "Chat.card.location.copyCoordinates", defaultValue: "Copy coordinates"),
                        systemImage: "document.on.document"
                    ) {
                        if let text = ChatLocationText.coordinates(location) { actions.copy(text) }
                    }
                    if let page = venuePage {
                        ChatCardActionButton(
                            title: String(localized: "Chat.card.location.about", defaultValue: "About the place"),
                            systemImage: "link"
                        ) {
                            openURL(page)
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Redrawn at the live location's end, when the clock alone ends it.
    private var liveLine: some View {
        TimelineView(.explicit([dateFromMicroseconds(location.liveUntil)])) { _ in
            // The clock, not the timeline's entry date: before the end the
            // timeline has no entry of its own to give.
            let now = Date()
            Text(ChatLocationText.liveLine(location, updated: updated, now: now) ?? "")
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(location.liveEnded(now: now) ? SharedStyle.Colors.Text.sub : SharedStyle.Colors.Elements.active)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    /// The venue's page, http or https only (libtacky checks it too).
    private var venuePage: URL? {
        guard LinkPreviewRules.webHost(location.uri) != nil else { return nil }
        return URL(string: location.uri)
    }
}
