import SwiftUI

/// The bar's title: the picture, the name and the line under it, one button to the chat's info.
struct ChatHeaderIdentity<Avatar: View>: View {
    let name: String
    /// a stranger's address under the name they chose (`ChatEntry.strangerAddress`)
    var address: String?
    let line: ChatHeaderLine
    /// what the button opens, for VoiceOver ("Contact info", "Group info")
    let infoLabel: String
    let action: () -> Void
    @ViewBuilder let avatar: () -> Avatar

    var body: some View {
        Button(action: action) {
            ChatHeaderIdentityLabel(name: name, address: address, line: line, avatar: avatar)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .kitLargeContent { Text(name) }
        .accessibilityHint(infoLabel)
        .accessibilityIdentifier("chat.header.info")
    }
}

/// The identity's face, worn too by a page about the same peer once its big picture scrolled away.
struct ChatHeaderIdentityLabel<Avatar: View>: View {
    let name: String
    var address: String?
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
                    if let encrypted = line.secretLock {
                        Image(systemName: "lock.fill")
                            .font(SharedStyle.Fonts.footnote)
                            .foregroundStyle(encrypted ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Text.sub)
                            .accessibilityLabel(SecretWords.title)
                    }
                    Text(name)
                        .font(SharedStyle.Fonts.screenTitle)
                        .foregroundStyle(SharedStyle.Colors.Text.main)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let tone = line.dotTone, ContactInfoHeader<EmptyView>.showsDot(tone) {
                        SharedPresenceDot(show: tone, size: SharedStyle.Fonts.element(SharedStyle.Space.x8))
                    }
                }
                ChatHeaderLineView(line: line, address: address)
            }
            .frame(maxWidth: centred ? nil : .infinity, alignment: .leading)
        }
    }
}

/// The line under the name (style guide 4в16): the timer's mark, a stranger's address, then the typing or the
/// status; the address gives way first, down to "…" and its tail, so the domain is always read.
private struct ChatHeaderLineView: View {
    let line: ChatHeaderLine
    let address: String?

    var body: some View {
        HStack(spacing: SharedStyle.Space.x4) {
            if line.timer > 0 {
                ChatHeaderTimerMark(seconds: line.timer)
                Text(verbatim: "·")
                    .accessibilityHidden(true)
            }
            if let address {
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

    private func addressed(_ shown: String) -> some View {
        HStack(spacing: SharedStyle.Space.x4) {
            Text(verbatim: shown)
                .foregroundStyle(SharedStyle.Colors.Text.sub)
                .fixedSize()
                .environment(\.layoutDirection, .leftToRight)
                .accessibilityLabel(address ?? shown)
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
            if let short = line.shortText {
                ViewThatFits(in: .horizontal) {
                    cut(line.text)
                    cut(short)
                        .accessibilityLabel(line.text)
                }
            } else {
                cut(line.text)
            }
        }
    }

    private func cut(_ shown: String) -> some View {
        Text(shown)
            .lineLimit(1)
            .truncationMode(.middle)
            .contentTransition(.opacity)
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
        .accessibilityLabel(DisappearingWords.mark(ttl: seconds, left: nil))
    }
}

/// three dots before "typing", one lit at a time; still under Reduce Motion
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
