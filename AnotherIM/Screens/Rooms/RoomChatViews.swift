import SwiftUI

// The pieces a group chat adds to the chat screen (GROUPCHATS-SPEC.md §5.4);
// its banner and gate are the chat's own (UI/Chat).

/// Who `@…` could mean, floating over the composer (it never changes the list's bottom inset, §0 p. 4).
/// After the people, "Everyone in the group" types `@all`, which goes out as
/// a mention of the whole room (anotherim-js views/composer.ts).
struct MentionSuggestionsView: View {
    static let everyoneLabel = String(localized: "Rooms.mention.everyone", defaultValue: "Everyone in the group")

    let candidates: [MentionCandidate]
    var offersEveryone = false
    let colorOf: (String) -> Color?
    /// The nick (or `all`) to complete the `@` with.
    let onPick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(candidates) { candidate in
                Button {
                    onPick(candidate.nick)
                } label: {
                    HStack(spacing: SharedStyle.Space.x8) {
                        Circle()
                            .fill(colorOf(candidate.nick) ?? SharedStyle.Colors.Elements.inactive)
                            .frame(width: 8, height: 8)
                        Text(candidate.nick)
                            .font(SharedStyle.Fonts.callout)
                            .foregroundStyle(candidate.isPresent ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let badge = RoomRankBadge.title(candidate.rank) {
                            Text(badge)
                                .font(SharedStyle.Fonts.caption2)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                    .padding(.horizontal, SharedStyle.Space.x12)
                    .padding(.vertical, SharedStyle.Space.x8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: "Rooms.mention.accessibility", defaultValue: "Mention \(candidate.nick)")))
            }
            if offersEveryone {
                Button {
                    onPick(RoomMentions.everyoneToken)
                } label: {
                    HStack(spacing: SharedStyle.Space.x8) {
                        Image(systemName: "person.3.fill")
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(SharedStyle.Colors.Elements.active)
                        Text(Self.everyoneLabel)
                            .font(SharedStyle.Fonts.callout)
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Text("@\(RoomMentions.everyoneToken)")
                            .font(SharedStyle.Fonts.caption2)
                            .foregroundStyle(SharedStyle.Colors.Text.sub)
                    }
                    .padding(.horizontal, SharedStyle.Space.x12)
                    .padding(.vertical, SharedStyle.Space.x8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .materialBackground(cornerRadius: SharedStyle.CornerRadius.default)
    }
}

/// The rank words (§3.4), text so they read without colour (§5.8).
enum RoomRankBadge {
    static func title(_ rank: RoomRank) -> String? {
        switch rank {
        case .owner: return String(localized: "Rooms.rank.owner", defaultValue: "Owner")
        case .admin: return String(localized: "Rooms.rank.admin", defaultValue: "Admin")
        case .moderator: return String(localized: "Rooms.rank.moderator", defaultValue: "Moderator")
        case .visitor: return String(localized: "Rooms.rank.visitor", defaultValue: "Reader")
        case .participant, .none: return nil
        }
    }
}

/// A stored room invite (`content.type == "invite"`), Join / Decline until answered.
struct RoomInviteCard: View {
    let invite: TackyRoomInvite
    let isOwn: Bool
    let onAccept: () -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            Label(String(localized: "Rooms.invite.title", defaultValue: "Group invitation"), systemImage: "person.3")
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            Text(invite.room)
                .font(SharedStyle.Fonts.callout)
                .lineLimit(2)
            if !invite.reason.isEmpty {
                Text(invite.reason)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
            switch invite.state {
            case .pending where !isOwn:
                HStack {
                    Button(String(localized: "Rooms.invite.accept", defaultValue: "Join"), action: onAccept)
                        .buttonStyle(.borderedProminent)
                    Button(String(localized: "Rooms.invite.decline", defaultValue: "Decline"), role: .destructive, action: onDecline)
                        .buttonStyle(.bordered)
                }

            case .pending:
                EmptyView()

            case .joined:
                Text(String(localized: "Rooms.invite.joined", defaultValue: "Joined"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)

            case .declined:
                Text(String(localized: "Rooms.invite.declined", defaultValue: "Declined"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .foregroundStyle(SharedStyle.Colors.Text.main)
    }
}

/// A stored group-call invite (`content.type == "call_invite"`).
struct RoomCallInviteCard: View {
    let invite: TackyCallInvite
    let isOwn: Bool
    let onJoin: (Bool) -> Void
    let onDecline: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SharedStyle.Space.x8) {
            Label(
                invite.video
                    ? String(localized: "Rooms.callInvite.video", defaultValue: "Group video call")
                    : String(localized: "Rooms.callInvite.audio", defaultValue: "Group call"),
                systemImage: invite.video ? "video.fill" : "phone.fill"
            )
            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
            if invite.active {
                Text(String(localized: "Rooms.callInvite.inCall", defaultValue: "You are in this call"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            } else if invite.isJoinable {
                HStack {
                    Button(String(localized: "Rooms.callInvite.join", defaultValue: "Join")) { onJoin(invite.video) }
                        .buttonStyle(.borderedProminent)
                    if !isOwn, invite.state == .pending {
                        Button(String(localized: "Rooms.invite.decline", defaultValue: "Decline"), role: .destructive, action: onDecline)
                            .buttonStyle(.bordered)
                    }
                }
            } else {
                Text(invite.state == .declined
                    ? String(localized: "Rooms.invite.declined", defaultValue: "Declined")
                    : String(localized: "Rooms.callInvite.ended", defaultValue: "The call has ended"))
                    .font(SharedStyle.Fonts.caption)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)
            }
        }
        .foregroundStyle(SharedStyle.Colors.Text.main)
    }
}

/// The body with the mentions it carries in bold and tinted.
enum MentionText {
    static func attributed(_ body: String, mentions: [TackyTypes.Mention], tint: Color) -> AttributedString {
        var text = AttributedString(body)
        for range in RoomMentions.highlightRanges(in: body, mentions: mentions) {
            guard let attributedRange = Range<AttributedString.Index>(range, in: text) else { continue }
            text[attributedRange].foregroundColor = tint
            text[attributedRange].inlinePresentationIntent = .stronglyEmphasized
        }
        return text
    }
}
