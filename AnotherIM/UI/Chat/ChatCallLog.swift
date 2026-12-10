import SwiftUI

/// A call that ended, in a bubble on the side of whoever placed it (anotherim-js call-log-row.ts): the title
/// ("Outgoing call", "Missed video call"), under it the arrow, out for ours and in for theirs, green when it
/// happened and red when it did not, with the time and how long it lasted; at the trailing edge the round that
/// rings back the same way, there while the contact takes calls and live while one can be placed. Its corners
/// join the author's run as a bubble's do.
struct ChatCallLogBubble: View {
    let call: TackyCallLog
    let date: Date
    var joinsAbove = false
    var joinsBelow = false
    /// observed here alone: only this row follows the chat's reach and a call going up or down
    @ObservedObject var callBack: ChatCallBack

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: SharedStyle.Space.x12) {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(call.title)
                    .font(SharedStyle.Fonts.messageText.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                HStack(spacing: SharedStyle.Space.x4) {
                    Image(systemName: call.outgoing ? "arrow.up.right" : "arrow.down.left")
                        .font(SharedStyle.Fonts.caption.weight(.bold))
                        .foregroundStyle(tone)
                    Text(call.detail(at: date))
                        .font(SharedStyle.Fonts.caption.monospacedDigit())
                        .foregroundStyle(ink.opacity(0.7))
                        .lineLimit(1)
                }
            }
            if callBack.isShown {
                Button { callBack.ring(video: call.video) } label: {
                    Image(systemName: call.video ? "video.fill" : "phone.fill")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(.white)
                        .frame(width: side, height: side)
                        .background(round, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(!callBack.canStart)
                .opacity(callBack.canStart ? 1 : SharedStyle.Dim.muted)
                .help(call.callBackLabel)
                .accessibilityIdentifier("chat.call.back")
            }
        }
        .padding(.init(top: SharedStyle.Bubble.top, leading: SharedStyle.Bubble.side, bottom: SharedStyle.Bubble.bottom, trailing: callBack.isShown ? SharedStyle.Space.x8 : SharedStyle.Bubble.side))
        .background(ground)
        .clipShape(shape)
        .contentShape(shape)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(call.accessibilityText(at: date))
        .accessibilityAction(named: call.callBackLabel) {
            if callBack.isShown { callBack.ring(video: call.video) }
        }
    }

    private var side: CGFloat {
        SharedStyle.scaled(36)
    }

    private var shape: ChatBubbleShape {
        ChatBubbleShape(isOwn: call.outgoing, joinsAbove: joinsAbove, joinsBelow: joinsBelow)
    }

    private var ink: Color {
        call.outgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }

    /// on our own bubble lifted toward its words, so it still reads on the accent
    private var tone: Color {
        let base = call.tone == .good ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Status.red
        return call.outgoing ? base.mix(with: SharedStyle.Colors.Chat.outboundAttr, by: 0.3) : base
    }

    private var round: AnyShapeStyle {
        call.outgoing && colorScheme == .dark ? AnyShapeStyle(.white.opacity(0.25)) : AnyShapeStyle(SharedStyle.Colors.Elements.activeFill)
    }

    private var ground: AnyShapeStyle {
        guard call.outgoing else { return AnyShapeStyle(SharedStyle.Colors.Chat.inbound) }
        return AnyShapeStyle(LinearGradient(
            colors: [SharedStyle.Colors.Chat.outboundStartGradient, SharedStyle.Colors.Chat.outboundEndGradient],
            startPoint: .top,
            endPoint: .bottom
        ))
    }
}

/// A call in a room: a centred line, the glyph, the title and the time; red when the call did not happen.
struct ChatCallLogLine: View {
    let call: TackyCallLog
    let date: Date

    var body: some View {
        KitPill(
            text: "\(call.title) · \(call.detail(at: date))",
            systemImage: call.video ? "video.fill" : "phone.fill",
            inRow: true,
            tint: call.tone == .bad ? SharedStyle.Colors.Status.red : nil
        )
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(call.accessibilityText(at: date))
    }
}
