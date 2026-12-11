import SwiftUI

// MARK: - Line

/// The line under the chat's name: who is typing, else what the chat is (a contact's presence, a room's
/// subtitle, Blocked), one line the two take turns in; and the presence dot after the name.
struct ChatHeaderLine: Equatable {
    enum Style: Equatable {
        case plain
        case typing
        case alert
    }

    let text: String
    let style: Style
    /// `PersonLine.tone` for the dot after the name; nil for none
    let dotTone: String?
    /// the disappearing-messages timer in force, in seconds: its mark leads the line
    var timer = 0
    /// a stranger's address before the words: the first to give way, never past "…" and its tail
    var address: String?

    static func contact(presence: PersonLine, isTyping: Bool, isBlocked: Bool) -> ChatHeaderLine {
        if isBlocked {
            return ChatHeaderLine(text: String(localized: "Chat.status.blocked"), style: .alert, dotTone: nil)
        }
        let dot = presence.tone == "offline" || presence.tone.isEmpty ? nil : presence.tone
        if isTyping {
            return ChatHeaderLine(text: String(localized: .chatStatusComposing), style: .typing, dotTone: dot)
        }
        return ChatHeaderLine(text: presence.text, style: .plain, dotTone: dot)
    }

    /// a room's subtitle names the typists while anyone types
    static func room(subtitle: String, typists: [String]) -> ChatHeaderLine {
        ChatHeaderLine(text: subtitle, style: typists.isEmpty ? .plain : .typing, dotTone: nil)
    }
}

// MARK: - Padlock

/// The header's padlock: closed while the chat is encrypted, open in the warning colour when it is not, and
/// for a 1:1 chat the keys to review or no device to encrypt to.
enum ChatHeaderPadlock: Equatable {
    case encrypted
    case review
    case noDevices
    case off

    init?(security: ChatSecurityState?) {
        switch security {
        case .encrypted: self = .encrypted
        case .review: self = .review
        case .noDevices: self = .noDevices
        case .disabled: self = .off
        case .loading, nil: return nil
        }
    }

    init?(roomSwitch: Bool?) {
        guard let roomSwitch else { return nil }
        self = roomSwitch ? .encrypted : .off
    }

    var systemImage: String {
        switch self {
        case .encrypted: "lock.fill"
        case .review: "lock.trianglebadge.exclamationmark"
        case .noDevices: "lock.slash"
        case .off: "lock.open"
        }
    }

    /// nil for the bar's own colour: only what gives something up stands out
    var tint: Color? {
        switch self {
        case .encrypted: nil
        case .review, .noDevices, .off: SharedStyle.Colors.Status.orange
        }
    }

    var label: String {
        switch self {
        case .encrypted: String(localized: .omemoPolicyEncrypted)
        case .review: String(localized: .omemoSyncKeysReview)
        case .noDevices: String(localized: .omemoSyncNoDevices)
        case .off: String(localized: .omemoPolicyDisabledThis)
        }
    }
}

// MARK: - Identity

/// The bar's title: the picture, the name and the line under it, one button to the chat's info.
struct ChatHeaderIdentity<Avatar: View>: View {
    let name: String
    let line: ChatHeaderLine
    let infoLabel: String
    let action: () -> Void
    @ViewBuilder let avatar: () -> Avatar

    var body: some View {
        Button(action: action) {
            ChatHeaderIdentityLabel(name: name, line: line, avatar: avatar)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(infoLabel)
        .accessibilityIdentifier("chat.header.info")
    }
}

/// The identity's face, worn too by a page about the same peer once its big picture scrolled away.
struct ChatHeaderIdentityLabel<Avatar: View>: View {
    let name: String
    let line: ChatHeaderLine
    /// in the middle of a centred bar: as wide as it needs
    var centred = false
    @ViewBuilder let avatar: () -> Avatar

    var body: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            avatar()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: SharedStyle.Space.x6) {
                    Text(name)
                        .font(SharedStyle.Fonts.screenTitle)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let tone = line.dotTone, let color = ContactInfoHeader<EmptyView>.toneColor(tone) {
                        Circle()
                            .fill(color)
                            .frame(width: SharedStyle.Fonts.element(SharedStyle.Space.x8), height: SharedStyle.Fonts.element(SharedStyle.Space.x8))
                            .accessibilityHidden(true)
                    }
                }
                ChatHeaderLineView(line: line)
            }
            .frame(maxWidth: centred ? nil : .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

private struct ChatHeaderLineView: View {
    let line: ChatHeaderLine

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if line.timer > 0 {
                ChatHeaderTimerMark(seconds: line.timer)
                Text(verbatim: "·")
                    .accessibilityHidden(true)
            }
            if let address = line.address {
                ViewThatFits(in: .horizontal) {
                    addressed(address).fixedSize()
                    addressed("…" + ChatEntry.addressTail(of: address)).fixedSize()
                    addressed("…" + ChatEntry.addressTail(of: address))
                }
            } else {
                words
            }
        }
        .font(SharedStyle.Fonts.caption)
        .foregroundStyle(color)
        .animation(SharedStyle.Motion.fade, value: line)
        .accessibilityAddTraits(line.style == .typing ? .updatesFrequently : [])
    }

    private func addressed(_ address: String) -> some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Text(verbatim: address)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .fixedSize()
            Text(verbatim: "·")
                .accessibilityHidden(true)
            words
        }
    }

    private var words: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if line.style == .typing {
                ChatTypingDots()
                    .transition(.opacity)
            }
            Text(line.text)
                .lineLimit(1)
                .truncationMode(.middle)
                .contentTransition(.opacity)
        }
    }

    private var color: Color {
        switch line.style {
        case .plain: SharedStyle.Colors.Text.sub
        case .typing: SharedStyle.Colors.Elements.active
        case .alert: SharedStyle.Colors.Status.red
        }
    }
}

/// three dots before "typing", one lit at a time; still under reduce motion
private struct ChatTypingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if reduceMotion {
                dots(lit: nil)
            } else {
                PhaseAnimator([0, 1, 2]) { phase in
                    dots(lit: phase)
                } animation: { _ in
                    .easeInOut(duration: 0.35)
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func dots(lit: Int?) -> some View {
        let side = SharedStyle.Fonts.element(SharedStyle.Space.x4)
        return HStack(spacing: SharedStyle.Space.x2) {
            ForEach(0 ..< 3, id: \.self) { index in
                Circle()
                    .frame(width: side, height: side)
                    .opacity(lit == nil || lit == index ? 1 : 0.35)
            }
        }
    }
}
