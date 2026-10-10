import SwiftUI

// The pieces a group chat adds to the chat screen (GROUPCHATS-SPEC.md §5.4).
// None of them is a row of the history list: the banner sits in the top
// bar's expandable stack (its height is the list's top inset, §0 p. 4), the
// suggestions float over the composer, the gates replace it.

/// The one strip above the history: our exit, a join refusal, an encrypted
/// send that failed, encryption lost, a call in progress, the subject.
struct RoomBannerView: View {
    let banner: RoomPresentation.Banner
    let nameOfJID: (String) -> String
    let onRejoin: () -> Void
    let onJoinCall: () -> Void
    let onShowEncryption: () -> Void
    let onShowInfo: () -> Void
    @State private var isSubjectExpanded = false

    var body: some View {
        content
            .font(SharedStyle.Fonts.body3)
            .padding(.horizontal, SharedStyle.Padding.default)
            .padding(.vertical, SharedStyle.Padding.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.12))
    }

    @ViewBuilder
    private var content: some View {
        switch banner {
        case .exit(let exit):
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                Image(systemName: "person.crop.circle.badge.xmark")
                Text(RoomPresentation.exitMessage(exit))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if canRejoin(after: exit) {
                    Button(String(localized: "Rooms.banner.rejoin", defaultValue: "Rejoin"), action: onRejoin)
                        .buttonStyle(.borderless)
                }
            }

        case .joinError(let error):
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                Image(systemName: "exclamationmark.triangle")
                Text(error.message)
                    .frame(maxWidth: .infinity, alignment: .leading)
                // A ban or a room that is gone has nothing to retry; a password or a nick is asked for.
                if error.isRetryable || error == .passwordRequired || error == .nickConflict {
                    Button(String(localized: .globalRetry), action: onRejoin)
                        .buttonStyle(.borderless)
                }
            }

        case .notSent(let members):
            Button(action: onShowEncryption) {
                HStack(spacing: SharedStyle.Spacing.halfBig) {
                    Image(systemName: "lock.trianglebadge.exclamationmark")
                    Text(RoomPresentation.notSentLine(members, name: nameOfJID))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

        case .encryptionLost(let reasons):
            Button(action: onShowEncryption) {
                HStack(spacing: SharedStyle.Spacing.halfBig) {
                    Image(systemName: "lock.open")
                    Text(String(localized: "Rooms.banner.encryptionLost", defaultValue: "Encryption in this group is off: \(reasons.map(RoomPresentation.reasonText).joined(separator: " "))"))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)

        case .call(let count, let joined):
            HStack(spacing: SharedStyle.Spacing.halfBig) {
                Image(systemName: "phone.fill")
                Text(String(localized: "Rooms.banner.call", defaultValue: "Call in progress · \(count) in it"))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !joined {
                    Button(String(localized: "Rooms.banner.joinCall", defaultValue: "Join"), action: onJoinCall)
                        .buttonStyle(.borderless)
                }
            }

        case .subject(let subject):
            Button {
                withAnimation(.easeOut(duration: 0.2)) { isSubjectExpanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: SharedStyle.Spacing.halfBig) {
                    Image(systemName: "text.quote")
                    Text(subject)
                        .lineLimit(isSubjectExpanded ? 6 : 1)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .foregroundStyle(SharedStyle.Colors.Text.main)
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button(String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: onShowInfo)
            }
        }
    }

    /// A destroyed room, or a ban, has nothing to rejoin.
    private func canRejoin(after exit: RoomExit) -> Bool {
        switch exit {
        case .destroyed, .banned: return false
        default: return true
        }
    }

    private var tint: Color {
        switch banner {
        case .exit, .joinError, .notSent: return SharedStyle.Colors.Status.red
        case .encryptionLost: return SharedStyle.Colors.Status.orange
        case .call: return SharedStyle.Colors.Status.green
        case .subject: return SharedStyle.Colors.Elements.inactive
        }
    }
}

/// In place of the composer when we cannot write: out of the room, or a visitor.
struct RoomComposerGate: View {
    enum Kind: Equatable {
        case notJoined
        case visitor
        case offline
    }

    let kind: Kind
    let action: () -> Void

    var body: some View {
        HStack(spacing: SharedStyle.Spacing.default) {
            Text(text)
                .font(SharedStyle.Fonts.body3)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .frame(maxWidth: .infinity, alignment: .leading)
            if kind != .offline {
                Button(buttonTitle, action: action)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(SharedStyle.Padding.medium)
        .materialBackground(cornerRadius: SharedStyle.CornerRadius.medium)
    }

    private var text: String {
        switch kind {
        case .notJoined: return String(localized: "Rooms.gate.notJoined", defaultValue: "You are not in this group.")
        case .visitor: return String(localized: "Rooms.gate.visitor", defaultValue: "Only members with a voice can write here.")
        case .offline: return String(localized: "Rooms.status.offline", defaultValue: "Not connected")
        }
    }

    private var buttonTitle: String {
        switch kind {
        case .notJoined: return String(localized: "Rooms.gate.join", defaultValue: "Join")
        case .visitor: return String(localized: "Rooms.gate.requestVoice", defaultValue: "Ask to write")
        case .offline: return ""
        }
    }
}

/// Who `@…` could mean, floating over the composer (it never changes the list's bottom inset, §0 p. 4).
struct MentionSuggestionsView: View {
    let candidates: [MentionCandidate]
    let colorOf: (String) -> Color?
    let onPick: (MentionCandidate) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(candidates) { candidate in
                Button {
                    onPick(candidate)
                } label: {
                    HStack(spacing: SharedStyle.Spacing.halfBig) {
                        Circle()
                            .fill(colorOf(candidate.nick) ?? SharedStyle.Colors.Elements.inactive)
                            .frame(width: 8, height: 8)
                        Text(candidate.nick)
                            .font(SharedStyle.Fonts.body2)
                            .foregroundStyle(candidate.isPresent ? SharedStyle.Colors.Text.main : SharedStyle.Colors.Text.sub)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if let badge = RoomRankBadge.title(candidate.rank) {
                            Text(badge)
                                .font(SharedStyle.Fonts.sub1)
                                .foregroundStyle(SharedStyle.Colors.Text.sub)
                        }
                    }
                    .padding(.horizontal, SharedStyle.Padding.medium)
                    .padding(.vertical, SharedStyle.Padding.small)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: "Rooms.mention.accessibility", defaultValue: "Mention \(candidate.nick)")))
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
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
            Label(String(localized: "Rooms.invite.title", defaultValue: "Group invitation"), systemImage: "person.3")
                .font(SharedStyle.Fonts.body3semibold)
            Text(invite.room)
                .font(SharedStyle.Fonts.body2)
                .lineLimit(2)
            if !invite.reason.isEmpty {
                Text(invite.reason)
                    .font(SharedStyle.Fonts.body3)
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
                    .font(SharedStyle.Fonts.body4)
                    .foregroundStyle(SharedStyle.Colors.Text.sub)

            case .declined:
                Text(String(localized: "Rooms.invite.declined", defaultValue: "Declined"))
                    .font(SharedStyle.Fonts.body4)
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
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
            Label(
                invite.video
                    ? String(localized: "Rooms.callInvite.video", defaultValue: "Group video call")
                    : String(localized: "Rooms.callInvite.audio", defaultValue: "Group call"),
                systemImage: invite.video ? "video.fill" : "phone.fill"
            )
            .font(SharedStyle.Fonts.body3semibold)
            if invite.active {
                Text(String(localized: "Rooms.callInvite.inCall", defaultValue: "You are in this call"))
                    .font(SharedStyle.Fonts.body4)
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
                    .font(SharedStyle.Fonts.body4)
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
