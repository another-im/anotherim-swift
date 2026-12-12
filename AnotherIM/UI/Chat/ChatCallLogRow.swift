import SwiftUI
import UIKit

/// A call that ended, as a bubble on the side of whoever placed it: the title ("Outgoing call", "Missed video
/// call"), under it the arrow, green when the call happened and red when it did not, the time and how long it
/// lasted, and the telephone (the camera for a video call) that rings back the same way. A call stands alone in a
/// run, so its bubble is rounded all round. In a room, the centred line, with nobody to ring back.
struct ChatCallLogRow: View {
    let call: TackyCallLog
    let date: Date
    var isRoom = false
    /// selection mode: no menu, as for a bubble
    var isSelecting = false
    /// observed by this row alone: the chat's reach and a call going up or down, at the same height either way
    @ObservedObject var callBack: ChatCallBack

    @ScaledMetric(relativeTo: .body) private var buttonSide = SharedStyle.Size.hitTarget

    var body: some View {
        if isRoom {
            line
        } else {
            ChatBubbleWidth(isOwn: call.outgoing) {
                bubble
                    .modifier(ChatBubbleHold(isEnabled: !isSelecting, trailing: call.outgoing, entries: { menuEntries }, lifted: { bubble }))
            }
        }
    }

    private var bubble: some View {
        HStack(spacing: SharedStyle.Space.x8) {
            VStack(alignment: .leading, spacing: SharedStyle.Space.x2) {
                Text(call.title)
                    .font(SharedStyle.Fonts.callout.weight(.semibold))
                    .foregroundStyle(ink)
                    .lineLimit(2)
                HStack(spacing: SharedStyle.Space.x4) {
                    Image(systemName: call.outgoing ? "arrow.up.right" : "arrow.down.left")
                        .font(SharedStyle.Fonts.caption2.weight(.semibold))
                        .foregroundStyle(toneColor)
                    Text(call.detail(at: date))
                        .font(SharedStyle.Fonts.messageMeta)
                        .foregroundStyle(ink.opacity(0.7))
                        .lineLimit(1)
                }
            }
            if callBack.isShown {
                Button {
                    callBack.ring(video: call.video)
                } label: {
                    Image(systemName: call.video ? "video.fill" : "phone.fill")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(call.outgoing ? SharedStyle.Colors.Chat.outboundQuote : SharedStyle.Colors.Elements.active)
                        .frame(width: buttonSide, height: buttonSide)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(!callBack.canStart)
                .opacity(callBack.canStart ? 1 : SharedStyle.Dim.muted)
                .padding(.vertical, -SharedStyle.Space.x6)
                .help(call.callBackLabel)
                .accessibilityIdentifier("chat.call.back")
            }
        }
        .padding(.init(top: SharedStyle.Bubble.top, leading: SharedStyle.Bubble.side, bottom: SharedStyle.Bubble.bottom, trailing: SharedStyle.Bubble.side))
        .background(call.outgoing ? SharedStyle.Colors.Chat.outbound : SharedStyle.Colors.Chat.inbound)
        .clipShape(ChatBubbleShape(isOwn: call.outgoing))
        .contentShape(ChatBubbleShape(isOwn: call.outgoing))
        // one element: the title and the line; the telephone is its action, named as its tooltip is
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(call.accessibilityText(at: date))
        .accessibilityAction(named: call.callBackLabel) {
            if callBack.isShown { callBack.ring(video: call.video) }
        }
    }

    private var menuEntries: [KitMenuEntry] {
        [.item(KitMenuItem(id: "copy", title: String(localized: .chatMessageActionsCopy), systemImage: "document.on.document") {
            UIPasteboard.general.string = call.text(at: date)
        })]
    }

    /// a room's centred line: the glyph, the title, the time; red when the call did not happen
    private var line: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Image(systemName: call.video ? "video.fill" : "phone.fill")
            Text(call.title)
            Text(call.detail(at: date))
        }
        .font(SharedStyle.Fonts.caption2)
        .foregroundStyle(call.tone == .bad ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(call.accessibilityText(at: date))
    }

    private var ink: Color {
        call.outgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }

    /// green when it happened, red when it did not; on our own bubble lifted toward its words, so they still read
    private var toneColor: Color {
        let base = call.tone == .good ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Status.red
        return call.outgoing ? base.mix(with: SharedStyle.Colors.Chat.outboundAttr, by: 0.3) : base
    }
}
