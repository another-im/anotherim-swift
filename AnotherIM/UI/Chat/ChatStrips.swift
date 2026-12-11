import SwiftUI

/// The strips under the chat's bar, in the bar's strip slot: a contact request, the encryption's state while it is
/// not plainly on, a group's banner, the pinned message. Their height is part of the bar's, so the list keeps the reader's
/// place as one comes or goes.
struct ChatStrips: View {
    let security: ChatSecurityState?
    let roomBanner: RoomPresentation.Banner?
    let room: RoomViewModel?
    let pins: ChatPinsModel
    let pinnedRows: [TackyMessageKey: TackyMessage]
    let onShowEncryption: () -> Void
    let onShowInfo: () -> Void
    let onRejoin: (RoomViewModel) -> Void
    let onJoinCall: (RoomViewModel) -> Void
    let onGotoPin: (Int64) -> Void
    let request: ChatContactRequest
    let chatName: String
    /// a stranger's address the bar already shows under the name
    var headerAddress: String?
    let onDeclineRequest: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ChatRequestStrip(request: request, chatName: chatName, headerAddress: headerAddress, onDecline: onDeclineRequest)
            if let security, security.isShown {
                ChatSecurityStrip(state: security, action: onShowEncryption)
            }
            if let roomBanner, let room {
                ChatRoomBannerStrip(
                    banner: roomBanner,
                    nameOfJID: room.displayName(ofJID:),
                    onRejoin: { onRejoin(room) },
                    onJoinCall: { onJoinCall(room) },
                    onShowEncryption: onShowEncryption,
                    onShowInfo: onShowInfo
                )
            }
            ChatPinStrip(pins: pins, window: pinnedRows, onGoto: onGotoPin)
        }
        .animation(SharedStyle.Motion.bar, value: security?.isShown)
        .animation(SharedStyle.Motion.bar, value: roomBanner)
    }
}

/// While the chat is not plainly encrypted: off, no device to encrypt to, keys to review; a tap the keys.
struct ChatSecurityStrip: View {
    let state: ChatSecurityState
    let action: () -> Void

    var body: some View {
        KitStrip(action: action) {
            if state == .loading {
                ProgressView()
                    .controlSize(.small)
            } else {
                Image(systemName: glyph)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(tint)
            }
            Text(text)
                .font(SharedStyle.Fonts.subheadline)
                .foregroundStyle(SharedStyle.Colors.Text.main)
                .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right")
                .font(SharedStyle.Fonts.caption.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Text.sub)
        }
        .accessibilityHint(String(localized: .omemoSecurityTitle))
        .accessibilityIdentifier("chat.strip.security")
    }

    private var glyph: String {
        switch state {
        case .loading: "arrow.circlepath"
        case .disabled: "lock.open"
        case .noDevices: "lock.slash"
        case .review: "lock.trianglebadge.exclamationmark"
        case .encrypted: "lock.fill"
        }
    }

    private var text: String {
        switch state {
        case .loading: String(localized: .omemoSyncStateLoading)
        case .disabled: String(localized: .omemoPolicyDisabledThis)
        case .noDevices: String(localized: .omemoSyncNoDevices)
        case .review: String(localized: .omemoSyncKeysReview)
        case .encrypted: String(localized: .omemoPolicyEncrypted)
        }
    }

    private var tint: Color {
        switch state {
        case .loading, .encrypted: SharedStyle.Colors.Text.sub
        case .review: SharedStyle.Colors.Status.orange
        case .disabled, .noDevices: SharedStyle.Colors.Status.red
        }
    }
}

/// A group's one strip: our exit, an encrypted send that failed, encryption lost, a call going on, the subject.
struct ChatRoomBannerStrip: View {
    let banner: RoomPresentation.Banner
    let nameOfJID: (String) -> String
    let onRejoin: () -> Void
    let onJoinCall: () -> Void
    let onShowEncryption: () -> Void
    let onShowInfo: () -> Void
    @State private var isSubjectExpanded = false

    var body: some View {
        switch banner {
        case .exit(let exit):
            KitStrip {
                glyph("person.crop.circle.badge.xmark", tint: SharedStyle.Colors.Status.red)
                words(RoomPresentation.exitMessage(exit))
                if canRejoin(after: exit) {
                    stripButton(String(localized: "Rooms.banner.rejoin", defaultValue: "Rejoin"), action: onRejoin)
                }
            }

        case .notSent(let members):
            KitStrip(action: onShowEncryption) {
                glyph("lock.trianglebadge.exclamationmark", tint: SharedStyle.Colors.Status.red)
                words(RoomPresentation.notSentLine(members, name: nameOfJID))
            }

        case .encryptionLost(let reasons):
            KitStrip(action: onShowEncryption) {
                glyph("lock.open", tint: SharedStyle.Colors.Status.orange)
                words(String(localized: "Rooms.banner.encryptionLost", defaultValue: "Encryption in this group is off: \(reasons.map(RoomPresentation.reasonText).joined(separator: ". "))"))
            }

        case .call(let count, let joined):
            KitStrip {
                glyph("phone.fill", tint: SharedStyle.Colors.Status.green)
                words(String(localized: "Rooms.banner.call", defaultValue: "Call in progress · \(count) in it"))
                if !joined {
                    stripButton(String(localized: "Rooms.banner.joinCall", defaultValue: "Join"), action: onJoinCall)
                }
            }

        case .subject(let subject):
            KitStrip(action: toggleSubject) {
                glyph("text.quote", tint: SharedStyle.Colors.Text.sub)
                Text(subject)
                    .font(SharedStyle.Fonts.subheadline)
                    .foregroundStyle(SharedStyle.Colors.Text.main)
                    .lineLimit(isSubjectExpanded ? 6 : 1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .kitHoldMenu {
                [.item(KitMenuItem(id: "info", title: String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: onShowInfo))]
            }
        }
    }

    private func toggleSubject() {
        withAnimation(SharedStyle.Motion.fade) { isSubjectExpanded.toggle() }
    }

    private func glyph(_ name: String, tint: Color) -> some View {
        Image(systemName: name)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(tint)
            .accessibilityHidden(true)
    }

    private func words(_ text: String) -> some View {
        Text(text)
            .font(SharedStyle.Fonts.subheadline)
            .foregroundStyle(SharedStyle.Colors.Text.main)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func stripButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                .foregroundStyle(SharedStyle.Colors.Elements.active)
                .frame(minHeight: SharedStyle.Size.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func canRejoin(after exit: RoomExit) -> Bool {
        switch exit {
        case .destroyed, .banned: false
        default: true
        }
    }
}

/// The small pin in a pinned message's meta, beside its time.
struct ChatPinGlyph: View {
    let color: Color

    var body: some View {
        Image(systemName: "pin.fill")
            .font(SharedStyle.Fonts.messageMeta)
            .foregroundStyle(color)
            .accessibilityLabel(String(localized: "Chat.pins.pinned", defaultValue: "Pinned"))
    }
}

/// A contact request answered in the asker's chat (style guide 4в26): under the bar, centred, who asks with their
/// address unless the bar says it, their words, then Decline and Accept halving the width.
struct ChatRequestStrip: View {
    @ObservedObject var request: ChatContactRequest
    let chatName: String
    var headerAddress: String?
    let onDecline: () -> Void

    @Environment(\.displayScale) private var displayScale

    var body: some View {
        if request.asking != nil {
            VStack(spacing: 0) {
                Rectangle()
                    .fill(SharedStyle.Colors.Shape.separator)
                    .frame(height: SharedStyle.Size.hairline / displayScale)
                VStack(spacing: SharedStyle.Space.x2) {
                    if let who = request.who(chatName: chatName, headerAddress: headerAddress) {
                        Text(who)
                            .font(SharedStyle.Fonts.subheadline.weight(.semibold))
                            .foregroundStyle(SharedStyle.Colors.Text.main)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Text(request.lineText)
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, SharedStyle.Space.x16)
                .padding(.top, SharedStyle.Space.x8)
                .accessibilityElement(children: .combine)
                KitStripAnswers(
                    declineTitle: ChatContactRequest.declineTitle,
                    acceptTitle: ChatContactRequest.acceptTitle,
                    onDecline: onDecline,
                    onAccept: { Task { await request.accept() } }
                )
            }
            .transition(.move(edge: .top).combined(with: .opacity))
            .accessibilityIdentifier("chat.request")
        }
    }
}
