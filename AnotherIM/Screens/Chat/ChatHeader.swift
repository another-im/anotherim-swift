import SwiftUI

// MARK: - Line

/// The chat header's line under the name (anotherim-js views/chat-view.ts
/// `#header`, its `.under` box): who is typing, else what the chat is --
/// a contact's presence line (`PersonLine`), a room's subtitle
/// (`RoomPresentation.subtitle`), Blocked -- one line that the two take
/// turns in, the typing in the accent as Telegram has it. And the presence
/// dot that goes on the name line (chat-view.ts `presenceDot`, the user,
/// 2026-10-31: "moved upstairs, to the nick line"), which stays while the
/// contact types, as the web reads it for the dot then too.
struct ChatHeaderLine: Equatable {
    enum Style: Equatable {
        case plain
        case typing
        /// Blocked: the line in the negative colour.
        case alert
    }

    let text: String
    let style: Style
    /// `PersonLine.tone` for the dot after the name; nil for none (a room, a blocked contact).
    let dotTone: String?
    /// The disappearing-messages timer in seconds, its mark before the words; 0 for none.
    var timer = 0

    /// A 1:1 chat's (or the chat with ourselves): blocked, else typing, else the presence line.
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

    /// A room's: its subtitle, which names the typists while anyone types
    /// (`RoomPresentation.subtitle`), in the accent then.
    static func room(subtitle: String, typists: [String]) -> ChatHeaderLine {
        ChatHeaderLine(text: subtitle, style: typists.isEmpty ? .plain : .typing, dotTone: nil)
    }
}

// MARK: - Padlock

/// The header's padlock (anotherim-js chat-view.ts `#lockButton`): drawn
/// once the chat's encryption is known, closed while its messages are
/// encrypted, open -- in the warning -- when they are not; a 1:1's says
/// too when keys wait for review or the contact has no device to encrypt
/// to, as the line under the header does (`ChatSecurityState`).
enum ChatHeaderPadlock: Equatable {
    case encrypted
    case review
    case noDevices
    case off

    /// A 1:1's, from the line under the header; none while it loads or where OMEMO is not offered.
    init?(security: ChatSecurityState?) {
        switch security {
        case .encrypted: self = .encrypted
        case .review: self = .review
        case .noDevices: self = .noDevices
        case .disabled: self = .off
        case .loading, nil: return nil
        }
    }

    /// A room's, from its switch (`ChatViewModel.encryptionSwitch`); none where the room cannot use OMEMO.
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

    /// Nil for the bar's own colour: only what gives something up stands out.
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

/// The header's middle (anotherim-js chat-view.ts `.who-button`, Signal's
/// header): the picture, the name with the presence dot after it, and the
/// line under it, as one button that opens the chat's info and takes the
/// bar up to the tools (the user, 2026-10-12: "let to open contact info
/// not only with clicking on exact chat name but in whole header").
struct ChatHeaderIdentity<Avatar: View>: View {
    let name: String
    /// a stranger's address under the name they chose (`ChatEntry.strangerAddress`)
    var address: String?
    let line: ChatHeaderLine
    /// What the button opens, for VoiceOver ("Contact info", "Group info").
    let infoLabel: String
    let action: () -> Void
    @ViewBuilder let avatar: () -> Avatar

    var body: some View {
        Button(action: action) {
            ChatHeaderIdentityLabel(name: name, address: address, line: line, avatar: avatar)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(infoLabel)
        .accessibilityIdentifier("chat.header.info")
    }
}

/// The identity's face, which a page about the same peer wears in its own
/// bar once its big picture has scrolled away (`SharedPagePeer`).
struct ChatHeaderIdentityLabel<Avatar: View>: View {
    @Environment(\.isWideWindow) private var isWideWindow
    let name: String
    var address: String?
    let line: ChatHeaderLine
    /// Drawn in the middle of a bar whose title is centred (a modal's page):
    /// as wide as it needs, not across the whole row from its leading edge.
    var centred = false
    @ViewBuilder let avatar: () -> Avatar

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            avatar()
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                HStack(spacing: SharedStyle.Space.x6) {
                    Text(name)
                        .font(SharedStyle.Fonts.rowTitle)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)

                    if let tone = line.dotTone, let color = ContactInfoHeader<EmptyView>.toneColor(tone) {
                        Circle()
                            .fill(color)
                            .frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                    }
                }

                if let address {
                    // under the name, as anotherim-js chat-view.ts `#strangerLine`: the address gives way
                    // first, down to its tail, then the line
                    HStack(spacing: SharedStyle.Space.x4) {
                        StrangerAddress(address: address, font: SharedStyle.Fonts.caption, keepsTail: true)
                        HStack(spacing: SharedStyle.Space.x4) {
                            Text(verbatim: "·")
                                .accessibilityHidden(true)
                            ChatHeaderLineView(line: line)
                        }
                        .font(SharedStyle.Fonts.caption)
                        .foregroundStyle(SharedStyle.Colors.Text.sub)
                        .layoutPriority(1)
                    }
                } else {
                    ChatHeaderLineView(line: line)
                }
            }
            .frame(maxWidth: centred ? nil : .infinity, alignment: .leading)
        }
    }
}

/// The address with a name the person chose themselves (anotherim-js
/// views/address-tag.ts): dim, one line, cut in the middle so the domain stays.
struct StrangerAddress: View {
    let address: String
    var font = SharedStyle.Fonts.rowDate
    /// never narrower than "…" and its tail (anotherim-js `splitAddress`), so the domain is always read
    var keepsTail = false

    var body: some View {
        ZStack(alignment: .leading) {
            if keepsTail {
                Text(verbatim: "…" + Self.tail(of: address))
                    .fixedSize()
                    .hidden()
            }
            Text(address)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .font(font)
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .environment(\.layoutDirection, .leftToRight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(address)
    }

    /// "@domain" when it is short enough, else the last ten characters, as anotherim-js `splitAddress`
    static func tail(of address: String) -> String {
        guard address.count > 14 else { return address }
        if let at = address.lastIndex(of: "@"), at != address.startIndex,
           address.distance(from: at, to: address.endIndex) <= 18 {
            return String(address[at...])
        }
        return String(address.suffix(10))
    }
}

/// The line under the name: one box, one line high, that the typing line
/// and the line it stands for take turns in (chat-view.ts `.under`, the
/// user, 2026-10-29: "The typing notification is still sometime overlaps
/// the status").
private struct ChatHeaderLineView: View {
    let line: ChatHeaderLine

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if line.timer > 0 {
                ChatHeaderTimerMark(seconds: line.timer)
                Text(verbatim: "·")
                    .accessibilityHidden(true)
            }
            if line.style == .typing {
                ChatTypingDots()
                    .transition(.opacity)
            }
            Text(line.text)
                .lineLimit(1)
                .contentTransition(.opacity)
        }
        .font(SharedStyle.Fonts.caption)
        .foregroundStyle(color)
        .animation(.easeInOut(duration: 0.2), value: line)
        .accessibilityAddTraits(line.style == .typing ? .updatesFrequently : [])
    }

    private var color: Color {
        switch line.style {
        case .plain: SharedStyle.Colors.Text.sub
        case .typing: SharedStyle.Colors.Elements.active
        case .alert: SharedStyle.Colors.Status.red
        }
    }
}

/// The timer's mark while one runs: the glyph and its length ("1d").
private struct ChatHeaderTimerMark: View {
    let seconds: Int

    var body: some View {
        HStack(spacing: SharedStyle.Space.x2) {
            Image(systemName: "timer")
            Text(DisappearingWords.short(seconds))
                .monospacedDigit()
        }
        .foregroundStyle(SharedStyle.Colors.Text.sub)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(
            localized: "Chat.disappearing.mark", defaultValue: "Disappearing messages: \(DisappearingWords.label(seconds))"
        ))
    }
}

/// The three dots before "typing" (anotherim-js `typingDots()`), one lit at a
/// time; still under Reduce Motion.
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
        HStack(spacing: SharedStyle.Space.x2) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .frame(width: 4, height: 4)
                    .opacity(lit == nil || lit == index ? 1 : 0.35)
            }
        }
    }
}
