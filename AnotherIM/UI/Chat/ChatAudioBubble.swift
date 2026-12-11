import SwiftUI

extension EnvironmentValues {
    /// the open chat's one player for its voice notes and sounds; nil outside a chat
    @Entry var chatAudio: ChatAudioPlayer?
    /// the open chat is a contact's, where pictures load by themselves (`ChatViewModel.autoFetchesAsContact`)
    @Entry var chatAutoFetchesAsContact = false
    /// takes the chat to the message at this stamp: the photo viewer's and a card's Show in Chat
    @Entry var showInChat: (@MainActor (Int64) -> Void)?
}

/// A voice note or any sound in a bubble, played through the chat's one player (style guide 4в24): starting one
/// stops another, and one that ends hands over to the next newer sound. The round button plays, pauses, loads a
/// file not here or calls its load off; a track's name stands over the bar, one line cut in the middle.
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
                if !attachment.isVoiceNote, !attachment.name.isEmpty {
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
                            .foregroundStyle(SharedStyle.Colors.Status.red)
                    } else if case .notLoaded = state, attachment.size > 0 {
                        Text(AttachmentFormatting.byteCount(attachment.size))
                            .foregroundStyle(ink.opacity(0.7))
                    }
                }
                .font(SharedStyle.Fonts.caption2)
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
        let whole = AttachmentFormatting.duration(milliseconds: total)
        guard isCurrent, position > 0 || isPlaying else { return whole }
        return "\(AttachmentFormatting.duration(milliseconds: position)) / \(whole)"
    }

    private func toggle() {
        if case .loading = state, !isCurrent {
            onCancel()
            return
        }
        if case .loading = state {
            player.forget(attachment.url)
            onCancel()
            return
        }
        player.toggle(attachment, state: state, load: onLoad)
    }
}

/// A sound outside a chat (a contact's files): a player of its own.
struct ChatAudioBubbleAlone: View {
    let attachment: TackyAttachment
    let state: AttachmentState
    let isOutgoing: Bool
    let onLoad: () -> Void
    let onCancel: () -> Void

    @StateObject private var player = ChatAudioPlayer()

    var body: some View {
        ChatAudioBubble(attachment: attachment, state: state, isOutgoing: isOutgoing, player: player, onLoad: onLoad, onCancel: onCancel)
            .onDisappear(perform: player.stop)
    }
}
