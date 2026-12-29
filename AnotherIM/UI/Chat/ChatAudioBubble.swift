import SwiftUI

/// A voice note or any sound in a bubble, played through the chat's one player (`ChatAudioPlayer`): starting one
/// stops another, and one that ends hands over to the next newer sound; outside a chat each bubble has its own.
struct AttachmentVoiceNoteView: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    let onLoad: () -> Void
    let onCancel: () -> Void

    @Environment(\.chatAudio) private var chatAudio
    @StateObject private var ownAudio = ChatAudioPlayer()

    var body: some View {
        ChatAudioBubble(
            attachment: attachment, state: state, isOutgoing: isOutgoing, player: chatAudio ?? ownAudio,
            onLoad: onLoad, onCancel: onCancel
        )
        .onDisappear {
            if chatAudio == nil { ownAudio.stop() }
        }
    }
}

/// The face (style guide 4в24): the round button plays, pauses, loads a file not here or calls its load off; a
/// track's name stands over the bar, one line cut in the middle; the time, the size or the failure and whether the
/// name is unconfirmed under it.
struct ChatAudioBubble: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    @ObservedObject var player: ChatAudioPlayer
    let onLoad: () -> Void
    let onCancel: () -> Void

    @ScaledMetric(relativeTo: .body) private var side: CGFloat = 40
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            Button(action: toggle) {
                ZStack {
                    Circle()
                        .fill(onAccent ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(SharedStyle.Colors.Elements.activeFill))
                    glyph
                }
                .frame(width: side, height: side)
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? String(localized: "Chat.audio.pause", defaultValue: "Pause") : String(localized: "Chat.audio.play", defaultValue: "Play"))
            .accessibilityValue(timeText)

            VStack(alignment: .leading, spacing: SharedStyle.Space.x4) {
                if showsName {
                    Text(attachment.name)
                        .font(SharedStyle.Fonts.subheadline)
                        .foregroundStyle(ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
                    .tint(isOutgoing ? ink : SharedStyle.Colors.Elements.active)
                HStack {
                    Text(timeText)
                        .monospacedDigit()
                        .foregroundStyle(ink.opacity(0.7))
                    Spacer(minLength: 0)
                    if case .failed = state {
                        Text(String(localized: "Chat.Attachments.downloadFailed", defaultValue: "Download failed"))
                            // red does not read on our own accent bubble in the dark
                            .foregroundStyle(onAccent ? ink : SharedStyle.Colors.Status.red)
                    } else if !details.isEmpty {
                        Text(details)
                            .foregroundStyle(ink.opacity(0.7))
                    }
                }
                .font(SharedStyle.Fonts.caption2)
                .help(showsName ? attachment.nameHelp : "")
            }
            .frame(minWidth: SharedStyle.Fonts.element(140))
        }
        .padding(.vertical, SharedStyle.Space.x4)
    }

    @ViewBuilder private var glyph: some View {
        switch state {
        case .loading(let fraction):
            AttachmentProgressRing(fraction: fraction, size: side * 0.65, lineWidth: 3)

        case .failed:
            Image(systemName: "exclamationmark")
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .foregroundStyle(.white)

        default:
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(SharedStyle.Fonts.body.weight(.semibold))
                .foregroundStyle(.white)
        }
    }

    private var showsName: Bool { !attachment.isVoiceNote && !attachment.name.isEmpty }

    /// the size until it is here, and a shown name's note; nothing over a load or a failure
    var details: String {
        switch state {
        case .notLoaded:
            let size = attachment.size > 0 ? AttachmentFormatting.byteCount(attachment.size) : ""
            return showsName ? attachment.nameNoted(size) : size

        case .loaded: return showsName ? attachment.nameNoted("") : ""
        case .loading, .failed: return ""
        }
    }

    /// our own bubble is the accent in the dark
    private var onAccent: Bool {
        isOutgoing && colorScheme == .dark
    }

    private var ink: Color {
        isOutgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }

    private var isCurrent: Bool { player.current == attachment.url }
    private var isPlaying: Bool { isCurrent && player.isPlaying }

    private var total: Int64 {
        isCurrent && player.durationMilliseconds > 0 ? player.durationMilliseconds : attachment.durationMilliseconds
    }

    private var position: Int64 { isCurrent ? player.positionMilliseconds : 0 }

    private var fraction: Double {
        total > 0 ? min(1, max(0, Double(position) / Double(total))) : 0
    }

    private var timeText: String {
        let whole = total > 0 ? AttachmentFormatting.duration(milliseconds: total) : ""
        guard isCurrent, position > 0 || isPlaying else { return whole }
        let at = AttachmentFormatting.duration(milliseconds: position)
        return total > 0 ? "\(at) / \(whole)" : at
    }

    private func toggle() {
        switch state {
        case .loaded:
            player.toggle(attachment, state: state)

        case .loading:
            player.forget(attachment.url)
            onCancel()

        case .notLoaded, .failed:
            player.toggle(attachment, state: state, load: onLoad)
        }
    }
}
