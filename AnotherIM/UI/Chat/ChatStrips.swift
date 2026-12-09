import SwiftUI

/// The strips under the chat's bar, in the bar's strip slot: the encryption's state while it is not plainly
/// on, a group's banner, the pinned message. Their height is part of the bar's, so the list keeps the reader's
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

    var body: some View {
        VStack(spacing: 0) {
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
            if ChatPinsModel.isAvailable {
                ChatPinStrip(pins: pins, window: pinnedRows, onGoto: onGotoPin)
            }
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
            .contextMenu {
                Button(String(localized: "Rooms.info.title", defaultValue: "Group info"), systemImage: "info.circle", action: onShowInfo)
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

/// The pinned message's strip: its place under the bar is kept, drawn only while pins are on
/// (`ChatPinsModel.isAvailable`, off until the sync store is read). A tap goes to the pin shown, the next
/// tap to the one pinned before; the cross unpins it.
struct ChatPinStrip: View {
    @ObservedObject var pins: ChatPinsModel
    let window: [TackyMessageKey: TackyMessage]
    let onGoto: (Int64) -> Void

    var body: some View {
        if let pin = pins.current {
            let row = pins.row(for: pin, window: window)
            KitStrip(action: { go(to: pin, row: row) }, content: {
                KitStripQuote(title: title, text: ChatPinsModel.preview(row))
                Button {
                    pins.unpin(pin)
                } label: {
                    Image(systemName: "xmark")
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .frame(minWidth: SharedStyle.Size.hitTarget, minHeight: SharedStyle.Size.hitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "ChatsList.actions.unpin", defaultValue: "Unpin"))
            })
            .accessibilityHint(String(localized: "Chat.pins.goto", defaultValue: "Go to the pinned message"))
            .accessibilityIdentifier("chat.pinnedBar")
            .task(id: pins.rowRead(pin, window: window)) {
                if pins.needsRow(pin, window: window) { await pins.loadRow(pin) }
            }
        }
    }

    private var title: String {
        let count = pins.shown.count
        guard count > 1 else { return String(localized: "Chat.pins.title", defaultValue: "Pinned message") }
        return String(localized: "Chat.pins.titleOf", defaultValue: "Pinned message \(pins.cursor % count + 1) of \(count)")
    }

    private func go(to pin: ChatPin, row: ChatPinsModel.Row) {
        var stamp = pin.timestamp
        if stamp == 0, case .stored(let message) = row { stamp = message.timestamp }
        if stamp > 0 { onGoto(stamp) }
        pins.advance()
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
