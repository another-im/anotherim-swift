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
            .font(SharedStyle.Fonts.subheadline)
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
        case .exit, .notSent: return SharedStyle.Colors.Status.red
        case .encryptionLost: return SharedStyle.Colors.Status.orange
        case .call: return SharedStyle.Colors.Status.green
        case .subject: return SharedStyle.Colors.Elements.inactive
        }
    }
}

/// In place of the composer when we cannot write (`RoomPresentation.gate`):
/// why, and the way back in, as anotherim-js views/room-gate.ts has it --
/// Join, Try again and another nickname for a refused join, Verify… for a
/// CAPTCHA put away, and for a destroyed room Remove and the room its owner
/// named, never Join. The draft under it is kept.
struct RoomComposerGate: View {
    let gate: RoomPresentation.Gate
    /// Join, Try again, Verify… or Ask to write: the gate's main way on.
    let onPrimary: () -> Void
    let onChangeNick: () -> Void
    let onRemove: () -> Void
    let onAltRoom: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: SharedStyle.Spacing.default) {
                why
                buttons
            }
            VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
                why
                HStack(spacing: SharedStyle.Spacing.default) {
                    Spacer(minLength: 0)
                    buttons
                }
            }
        }
        .padding(SharedStyle.Padding.medium)
        .materialBackground(cornerRadius: SharedStyle.CornerRadius.medium)
    }

    private var why: some View {
        Text(gate.why)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.sub)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var buttons: some View {
        switch gate.kind {
        case .destroyed(let altRoom):
            if !altRoom.isEmpty {
                Button(String(localized: "Rooms.gate.altRoom", defaultValue: "Go to the new group"), action: onAltRoom)
                    .buttonStyle(.bordered)
            }
            Button(String(localized: "Rooms.gate.remove", defaultValue: "Remove"), role: .destructive, action: onRemove)
                .buttonStyle(.borderedProminent)

        case .verify:
            Button(String(localized: "Rooms.gate.verifyButton", defaultValue: "Verify…"), action: onPrimary)
                .buttonStyle(.borderedProminent)

        case .joinFailed(let failure):
            if failure.offersNickChange {
                Button(String(localized: "Rooms.gate.changeNick", defaultValue: "Change my nickname…"), action: onChangeNick)
                    .buttonStyle(.bordered)
            }
            Button(String(localized: "Rooms.gate.tryAgain", defaultValue: "Try again"), action: onPrimary)
                .buttonStyle(.borderedProminent)

        case .notJoined:
            Button(String(localized: "Rooms.gate.join", defaultValue: "Join"), action: onPrimary)
                .buttonStyle(.borderedProminent)

        case .visitor:
            Button(String(localized: "Rooms.gate.requestVoice", defaultValue: "Ask to write"), action: onPrimary)
                .buttonStyle(.borderedProminent)
        }
    }
}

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
                    HStack(spacing: SharedStyle.Spacing.halfBig) {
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
                    .padding(.horizontal, SharedStyle.Padding.medium)
                    .padding(.vertical, SharedStyle.Padding.small)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(String(localized: "Rooms.mention.accessibility", defaultValue: "Mention \(candidate.nick)")))
            }
            if offersEveryone {
                Button {
                    onPick(RoomMentions.everyoneToken)
                } label: {
                    HStack(spacing: SharedStyle.Spacing.halfBig) {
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
                    .padding(.horizontal, SharedStyle.Padding.medium)
                    .padding(.vertical, SharedStyle.Padding.small)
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
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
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
        VStack(alignment: .leading, spacing: SharedStyle.Spacing.halfBig) {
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
