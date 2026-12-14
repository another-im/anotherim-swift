import SwiftUI

/// A card in a bubble: its picture or a glyph on a round, a title and its lines, and its actions under a rule,
/// halving or thirding the card's width with thin rules between them (as the contact request's answers do,
/// style guide 4в26); where they do not fit side by side, one under another. The bubble's words' colour on our
/// own, the accent on theirs. Every line has a limit and every picture a fixed side, so the height follows the
/// width alone and the row is measured once.
struct ChatCard<Picture: View, Lines: View>: View {
    let isOwn: Bool
    var actions: [ChatCardAction] = []
    @ViewBuilder var picture: () -> Picture
    @ViewBuilder var lines: () -> Lines

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            HStack(alignment: .top, spacing: SharedStyle.Space.x12) {
                picture()
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    lines()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !actions.isEmpty {
                VStack(spacing: 0) {
                    rule(horizontal: true)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 0) {
                            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                                if index > 0 { rule(horizontal: false) }
                                button(action, whole: true)
                            }
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(actions.enumerated()), id: \.offset) { index, action in
                                if index > 0 { rule(horizontal: true) }
                                button(action)
                            }
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, -SharedStyle.Space.x4)
            }
        }
        .frame(minWidth: SharedStyle.scaled(ChatCardMeasure.leastWidth), alignment: .leading)
        .accessibilityElement(children: .contain)
    }

    /// `whole`: side by side the words are never cut, so a row that would cut them does not fit
    private func button(_ action: ChatCardAction, whole: Bool = false) -> some View {
        Button(action: action.action) {
            Text(action.title)
                .font(action.isMain ? SharedStyle.Fonts.subheadline.weight(.semibold) : SharedStyle.Fonts.subheadline)
                .foregroundStyle(action.isDestructive ? SharedStyle.Colors.Status.red : tint)
                .lineLimit(whole ? 1 : 2)
                .fixedSize(horizontal: whole, vertical: false)
                .padding(.horizontal, SharedStyle.Space.x8)
                .frame(maxWidth: .infinity, minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func rule(horizontal: Bool) -> some View {
        Rectangle()
            .fill(ink.opacity(0.15))
            .frame(width: horizontal ? nil : SharedStyle.Size.hairline / displayScale, height: horizontal ? SharedStyle.Size.hairline / displayScale : nil)
            .padding(.vertical, horizontal ? 0 : SharedStyle.Space.x8)
    }

    private var ink: Color {
        isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }

    private var tint: Color {
        isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Elements.active
    }
}

/// One of a card's actions.
struct ChatCardAction {
    let title: String
    var isMain = false
    var isDestructive = false
    let action: () -> Void
}

enum ChatCardMeasure {
    /// a card is no narrower than this, so two actions fit side by side
    static let leastWidth: CGFloat = 220
    /// the picture's side
    static let picture: CGFloat = 40
}

/// A card's glyph on its round: white on the accent for theirs, on the words' wash for our own.
struct ChatCardGlyph: View {
    let systemImage: String
    let isOwn: Bool

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let side = SharedStyle.scaled(ChatCardMeasure.picture)
        Image(systemName: systemImage)
            .font(SharedStyle.Fonts.body.weight(.semibold))
            .foregroundStyle(.white)
            .frame(width: side, height: side)
            .background(isOwn && colorScheme == .dark ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(SharedStyle.Colors.Elements.activeFill), in: Circle())
            .accessibilityHidden(true)
    }
}

/// A card's title and lines in the bubble's words.
struct ChatCardLines: View {
    let title: String
    var lines: [String] = []
    let isOwn: Bool

    var body: some View {
        Text(title)
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            .foregroundStyle(ink)
            .lineLimit(2)
        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
            Text(line)
                .font(SharedStyle.Fonts.caption)
                .foregroundStyle(ink.opacity(0.7))
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }

    private var ink: Color {
        isOwn ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }
}

// MARK: - The cards

/// A shared contact (anotherim-js contact-card.ts): the picture when the card names an address, the name the
/// sender gave, the address and the phones; Message, Add contact and Copy. Nothing is added without the reader's
/// tap: the name is only the sender's word. Add contact is always offered (a roster read after the row was
/// measured would change its height); the sheet tells who is in already.
struct ChatContactCardView: View {
    let avatars: AvatarService
    let card: TackyContactCard
    let owner: BareJID
    let isOwnBubble: Bool

    @Environment(\.chatCardActions) private var actions

    var body: some View {
        ChatCard(isOwn: isOwnBubble, actions: cardActions) {
            if let jid {
                KitAvatar(avatars: avatars, jid: jid, account: owner, size: .small, name: card.displayName)
            } else {
                ChatCardGlyph(systemImage: "person.fill", isOwn: isOwnBubble)
            }
        } lines: {
            ChatCardLines(title: card.displayName ?? ChatLocationText.contactWord, lines: Self.addressLines(of: card), isOwn: isOwnBubble)
            // a tap on a phone copies it, as develop's card did
            ForEach(Array(Self.phoneLines(of: card).enumerated()), id: \.offset) { _, phone in
                Button {
                    actions.copy(phone)
                } label: {
                    Text(phone)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle((isOwnBubble ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr).opacity(0.7))
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .accessibilityHint(String(localized: .chatMessageActionsCopy))
            }
        }
    }

    /// the address under the name, unless it is the name
    static func addressLines(of card: TackyContactCard) -> [String] {
        !card.jid.isEmpty && card.jid != card.displayName ? [card.jid] : []
    }

    /// the phones under it, each copied by a tap; a card of phones alone is headed by the first, not said twice
    static func phoneLines(of card: TackyContactCard) -> [String] {
        card.phones.filter { $0 != card.displayName }
    }

    private var cardActions: [ChatCardAction] {
        guard jid != owner, !card.addressToAdd.isEmpty else { return [] }
        var list: [ChatCardAction] = []
        if let jid {
            list.append(ChatCardAction(title: String(localized: "Chat.card.contact.message", defaultValue: "Message"), isMain: true) { actions.openChat(jid) })
        }
        list.append(ChatCardAction(title: String(localized: "Chat.card.contact.add", defaultValue: "Add contact")) { actions.addContact(card.addressToAdd, card.name) })
        list.append(ChatCardAction(title: String(localized: .chatMessageActionsCopy)) {
            actions.copy(card.jid.isEmpty ? card.phones.joined(separator: "\n") : card.jid)
        })
        return list
    }

    private var jid: BareJID? {
        card.jid.isEmpty ? nil : try? BareJID(card.jid)
    }
}

/// A shared place (XEP-0080) or a live location: the name and address, the coordinates and how near, until when
/// a live one runs; Open in maps, Copy coordinates, About the place for a venue with a page. No map is drawn: a
/// tile fetched for the card would tell its server which place was shared. The live line is one line whatever it
/// says, and redrawn when the clock alone ends it.
struct ChatLocationCardView: View {
    let location: TackyLocation
    /// when the place last moved: the row's correction stamp, else its own
    let updated: Date
    let isOwnBubble: Bool

    @Environment(\.openURL) private var openURL
    @Environment(\.chatCardActions) private var actions

    var body: some View {
        ChatCard(isOwn: isOwnBubble, actions: cardActions) {
            ChatCardGlyph(systemImage: location.isLive ? "location.fill" : "mappin", isOwn: isOwnBubble)
        } lines: {
            ChatCardLines(title: ChatLocationText.title(location), lines: details, isOwn: isOwnBubble)
            if location.isLive {
                TimelineView(.explicit([dateFromMicroseconds(location.liveUntil)])) { _ in
                    let now = Date()
                    Text(ChatLocationText.liveLine(location, updated: updated, now: now) ?? "")
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(location.liveEnded(now: now) || isOwnBubble ? ink.opacity(0.7) : SharedStyle.Colors.Elements.active)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
        }
    }

    private var details: [String] {
        var lines: [String] = []
        if !location.place.isEmpty, location.place != location.name { lines.append(location.place) }
        if let line = ChatLocationText.coordinatesLine(location) { lines.append(line) }
        return lines
    }

    private var cardActions: [ChatCardAction] {
        guard location.hasCoordinates else { return [] }
        var list = [
            ChatCardAction(title: String(localized: "Chat.card.location.openInMaps", defaultValue: "Open in maps"), isMain: true) {
                if let url = ChatLocationText.mapsURL(location) { openURL(url) }
            },
            ChatCardAction(title: String(localized: "Chat.card.location.copyCoordinates", defaultValue: "Copy coordinates")) {
                if let text = ChatLocationText.coordinates(location) { actions.copy(text) }
            }
        ]
        if LinkPreviewRules.webHost(location.uri) != nil, let page = URL(string: location.uri) {
            list.append(ChatCardAction(title: String(localized: "Chat.card.location.about", defaultValue: "About the place")) { openURL(page) })
        }
        return list
    }

    private var ink: Color {
        isOwnBubble ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }
}

/// A group invitation: Join and Decline until answered, then the answer.
struct ChatRoomInviteCard: View {
    let invite: TackyRoomInvite
    let isOwn: Bool
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        ChatCard(isOwn: isOwn, actions: cardActions) {
            ChatCardGlyph(systemImage: "person.3.fill", isOwn: isOwn)
        } lines: {
            ChatCardLines(title: String(localized: "Rooms.invite.title", defaultValue: "Group invitation"), lines: details, isOwn: isOwn)
        }
    }

    private var details: [String] {
        var lines = [invite.room]
        if !invite.reason.isEmpty { lines.append(invite.reason) }
        switch invite.state {
        case .joined: lines.append(String(localized: "Rooms.invite.joined", defaultValue: "Joined"))
        case .declined: lines.append(String(localized: "Rooms.invite.declined", defaultValue: "Declined"))
        case .pending: break
        }
        return lines
    }

    private var cardActions: [ChatCardAction] {
        guard invite.state == .pending, !isOwn else { return [] }
        return [
            ChatCardAction(title: String(localized: "Rooms.invite.decline", defaultValue: "Decline"), action: onDecline),
            ChatCardAction(title: String(localized: "Rooms.invite.accept", defaultValue: "Join"), isMain: true, action: onAccept)
        ]
    }
}

/// A group call's invitation: Join (and Decline for theirs) while it runs, else how it ended.
struct ChatCallInviteCard: View {
    let invite: TackyCallInvite
    let isOwn: Bool
    let onJoin: (Bool) -> Void
    let onDecline: () -> Void

    var body: some View {
        ChatCard(isOwn: isOwn, actions: cardActions) {
            ChatCardGlyph(systemImage: invite.video ? "video.fill" : "phone.fill", isOwn: isOwn)
        } lines: {
            ChatCardLines(
                title: invite.video
                    ? String(localized: "Rooms.callInvite.video", defaultValue: "Group video call")
                    : String(localized: "Rooms.callInvite.audio", defaultValue: "Group call"),
                lines: [state].compactMap(\.self),
                isOwn: isOwn
            )
        }
    }

    private var state: String? {
        if invite.active { return String(localized: "Rooms.callInvite.inCall", defaultValue: "You are in this call") }
        if invite.isJoinable { return nil }
        return invite.state == .declined
            ? String(localized: "Rooms.invite.declined", defaultValue: "Declined")
            : String(localized: "Rooms.callInvite.ended", defaultValue: "The call has ended")
    }

    private var cardActions: [ChatCardAction] {
        guard !invite.active, invite.isJoinable else { return [] }
        var list: [ChatCardAction] = []
        if !isOwn, invite.state == .pending {
            list.append(ChatCardAction(title: String(localized: "Rooms.invite.decline", defaultValue: "Decline"), action: onDecline))
        }
        list.append(ChatCardAction(title: String(localized: "Rooms.callInvite.join", defaultValue: "Join"), isMain: true) { onJoin(invite.video) })
        return list
    }
}

/// A link's preview under the words (XEP-0511), as the sender's app attached it: the accent rule, the link's host,
/// the page's title, two lines of its description and its picture; a tap opens the link. Nothing is fetched: the
/// picture is the `data:` URI the message carried.
struct ChatLinkCard: View {
    let preview: TackyLinkPreview
    let accent: Color
    let ink: Color

    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            if let url = URL(string: preview.url) { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: SharedStyle.Space.x8) {
                VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                    Text(preview.host)
                        .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                        .foregroundStyle(accent)
                        .lineLimit(1)
                    if !preview.title.isEmpty {
                        Text(preview.title)
                            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                            .foregroundStyle(ink)
                            .lineLimit(2)
                    }
                    if !preview.summary.isEmpty {
                        Text(preview.summary)
                            .font(SharedStyle.Fonts.subheadline)
                            .foregroundStyle(ink)
                            .lineLimit(3)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let image = LinkPreviewImageCache.image(preview) {
                    let side = SharedStyle.scaled(56)
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: side, height: side)
                        .clipShape(RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
                        .accessibilityHidden(true)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, SharedStyle.Space.x6)
            .padding(.leading, SharedStyle.Space.x12)
            .padding(.trailing, SharedStyle.Space.x8)
            .background(accent.opacity(0.1), in: RoundedRectangle(cornerRadius: SharedStyle.Radius.small, style: .continuous))
            .overlay(alignment: .leading) {
                UnevenRoundedRectangle(topLeadingRadius: SharedStyle.Radius.small, bottomLeadingRadius: SharedStyle.Radius.small, style: .continuous)
                    .fill(accent)
                    .frame(width: SharedStyle.Space.x2)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Chat.card.link.label", defaultValue: "Link preview: \(preview.title.isEmpty ? preview.host : preview.title)"))
        .accessibilityHint(preview.url)
    }
}
