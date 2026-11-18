import Combine
import SwiftUI
import UIKit

// MARK: - Call log row
/// A call that ended, as a bubble on the side of whoever placed it
/// (anotherim-js call-log-row.ts, Telegram's call entries): ours on the
/// right in our own bubble, theirs on the left in theirs; a bold title
/// ("Outgoing call", "Missed video call"), under it an arrow -- up and out
/// for ours, down and in for theirs, green when the call happened and red
/// when it did not -- with the time and how long it lasted, and at the
/// right the telephone (the camera for a video call) that rings the
/// contact back the same way. libtacky logs the call as a row whose
/// `content.type` is `call`, `is_outgoing` false on every such row: the
/// content's `direction` picks the side. In a room (libtacky logs no call
/// into one today) the centred line, with nobody to ring back.
struct ChatCallLogRow: View {
    let call: TackyCallLog
    let date: Date
    var isRoom = false
    /// Selection mode: no menu, as for a bubble.
    var isSelecting = false
    /// Not observed by the message row: only this row follows the chat's
    /// reach and a call going up or down, at the same height either way.
    @ObservedObject var callBack: ChatCallBack

    /// The telephone's circle: a little into the bubble's padding above
    /// and below (`.back`'s 36 px and -4 px margins), so the bubble is no
    /// taller than its two lines need, with or without it.
    private static let buttonSide: CGFloat = SharedStyle.isMac ? 30 : 36
    private static let buttonInset: CGFloat = 4

    var body: some View {
        if isRoom {
            line
        } else {
            bubble
        }
    }

    private var bubble: some View {
        HStack(spacing: SharedStyle.Space.x4) {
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
                        .font(SharedStyle.Fonts.caption2)
                        .foregroundStyle(ink)
                        .opacity(0.7)
                        .lineLimit(1)
                }
            }
            .frame(minHeight: Self.buttonSide - 2 * Self.buttonInset)
            if callBack.isShown {
                Button {
                    callBack.ring(video: call.video)
                } label: {
                    Image(systemName: call.video ? "video.fill" : "phone.fill")
                        .font(SharedStyle.Fonts.body)
                        .foregroundStyle(call.outgoing ? SharedStyle.Colors.Chat.outboundQuote : SharedStyle.Colors.Elements.active)
                        .frame(width: Self.buttonSide, height: Self.buttonSide)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .disabled(!callBack.canStart)
                .opacity(callBack.canStart ? 1 : 0.5)
                .padding(.vertical, -Self.buttonInset)
                .help(call.callBackLabel)
                .accessibilityIdentifier("chat.call.back")
            }
        }
        .padding(.init(top: SharedStyle.Bubble.top, leading: SharedStyle.Bubble.side, bottom: SharedStyle.Bubble.bottom, trailing: SharedStyle.Bubble.side))
        .background(background)
        .clipShape(ChatMessageBubble())
        .contentShape(ChatMessageBubble())
        .contextMenu {
            if !isSelecting {
                Button(String(localized: .chatMessageActionsCopy), systemImage: "document.on.document") {
                    UIPasteboard.general.string = call.text(at: date)
                }
            }
        }
        // One element: the title and the line under it; the telephone is
        // its action, named as its tooltip is.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(call.accessibilityText(at: date))
        .accessibilityAction(named: call.callBackLabel) {
            if callBack.isShown { callBack.ring(video: call.video) }
        }
        .modifier(ChatBubbleWidth(isOwn: call.outgoing))
    }

    /// A room's centred line: the glyph, the title, the time; red when the call did not happen.
    private var line: some View {
        HStack(spacing: SharedStyle.Space.x6) {
            Image(systemName: call.video ? "video.fill" : "phone.fill")
            Text(call.title)
            Text(call.detail(at: date))
                .font(SharedStyle.Fonts.caption2)
        }
        .font(SharedStyle.Fonts.caption2)
        .foregroundStyle(call.tone == .bad ? SharedStyle.Colors.Status.red : SharedStyle.Colors.Text.sub)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(call.accessibilityText(at: date))
    }

    /// The bubble's words' colour: ours on the accent, theirs on theirs.
    private var ink: Color {
        call.outgoing ? SharedStyle.Colors.Chat.outboundAttr : SharedStyle.Colors.Chat.inboundAttr
    }

    /// Green when it happened, red when it did not; on our own accent
    /// bubble lifted toward its words, so they still read on it.
    private var toneColor: Color {
        let base = call.tone == .good ? SharedStyle.Colors.Status.green : SharedStyle.Colors.Status.red
        return call.outgoing ? base.mix(with: SharedStyle.Colors.Chat.outboundAttr, by: 0.3) : base
    }

    private var background: AnyShapeStyle {
        guard call.outgoing else { return AnyShapeStyle(SharedStyle.Colors.Chat.inbound) }
        return AnyShapeStyle(LinearGradient(
            colors: [SharedStyle.Colors.Chat.outboundStartGradient, SharedStyle.Colors.Chat.outboundEndGradient],
            startPoint: .top,
            endPoint: .bottom
        ))
    }
}

// MARK: - Words
/// A logged call's title, line and mark (call-log-row.ts `callTitle`,
/// `callDetail`, `callTone`), Telegram's words.
extension TackyCallLog {
    /// Whether the call happened (`good`, a green arrow) or did not (`bad`, red).
    enum Tone: Equatable {
        case good, bad
    }

    var tone: Tone {
        switch state {
        case .ended, .otherDevice: .good
        case .missed, .unanswered, .declined, .failed: .bad
        }
    }

    /// Which way a call that connected went, else what became of it:
    /// missed (theirs, nobody here answered), cancelled (ours, they never
    /// answered), declined (by either side), failed.
    var title: String {
        switch state {
        case .ended:
            if outgoing {
                return video
                    ? String(localized: "Calls.row.outgoingVideo", defaultValue: "Outgoing video call")
                    : String(localized: "Calls.log.outgoing", defaultValue: "Outgoing call")
            }
            return video
                ? String(localized: "Calls.row.incomingVideo", defaultValue: "Incoming video call")
                : String(localized: "Calls.log.incoming", defaultValue: "Incoming call")

        case .missed:
            return video
                ? String(localized: "Calls.row.missedVideo", defaultValue: "Missed video call")
                : String(localized: "Calls.log.missed", defaultValue: "Missed call")

        case .unanswered:
            return video
                ? String(localized: "Calls.row.cancelledVideo", defaultValue: "Cancelled video call")
                : String(localized: "Calls.row.cancelled", defaultValue: "Cancelled call")

        case .declined:
            return video
                ? String(localized: "Calls.row.declinedVideo", defaultValue: "Declined video call")
                : String(localized: "Calls.row.declined", defaultValue: "Declined call")

        case .failed:
            return video
                ? String(localized: "Calls.row.failedVideo", defaultValue: "Failed video call")
                : String(localized: "Calls.row.failed", defaultValue: "Failed call")

        case .otherDevice:
            return String(localized: "Calls.log.otherDevice", defaultValue: "Answered on another device")
        }
    }

    /// How long a call that connected lasted, in words: seconds under a
    /// minute, whole minutes after (format.ts `callSpan`); `""` under a second.
    var span: String {
        guard state == .ended else { return "" }
        let seconds = durationMilliseconds / 1000
        guard seconds >= 1 else { return "" }
        let unit: Duration.UnitsFormatStyle.Unit = seconds < 60 ? .seconds : .minutes
        return Duration.seconds(seconds).formatted(.units(allowed: [unit], width: .wide, fractionalPart: .hide(rounded: .down)))
    }

    /// The line under the title: the time the call ended, and how long it lasted when it connected.
    @MainActor func detail(at date: Date) -> String {
        let time = ChatDateFormatting.timeOfDayFormatter.string(from: date)
        let span = span
        return span.isEmpty ? time : String(localized: "Calls.row.detail", defaultValue: "\(time), \(span)")
    }

    /// The entry as text, for Copy: the title over the line under it.
    @MainActor func text(at date: Date) -> String {
        "\(title)\n\(detail(at: date))"
    }

    /// VoiceOver's: the title, then the line, read as one.
    @MainActor func accessibilityText(at date: Date) -> String {
        "\(title), \(detail(at: date))"
    }

    /// The telephone's name, which says how it rings back.
    var callBackLabel: String {
        video
            ? String(localized: "Calls.row.videoCall", defaultValue: "Video call")
            : String(localized: "Calls.row.audioCall", defaultValue: "Audio call")
    }
}

// MARK: - Ringing back
/// Whether a logged call's telephone is there and rings, for every call
/// row of one chat: there while the contact can take a call at all (the
/// entry's `callable`, a 1:1 we have not blocked; anotherim-js hands the
/// row no jid otherwise), and live while the chat is online and no call
/// is already up (`busy`). A tap starts the call the chat header's button
/// starts. Observed by the call rows alone, so nothing else redraws.
@MainActor
final class ChatCallBack: ObservableObject {
    /// For a row with no chat to ring from (a preview, a test).
    static let none = ChatCallBack()

    @Published private(set) var isShown = false
    @Published private(set) var canStart = false

    private var isReady = false
    private let isBusy: () -> Bool
    private let start: (Bool) -> Void
    private var watch: AnyCancellable?

    /// `calls` is watched for a call going up or down; `start` places the call, audio or video.
    init(calls: CallsModel? = nil, start: @escaping (Bool) -> Void = { _ in }) {
        isBusy = { [weak calls] in calls?.hasLiveCall ?? false }
        self.start = start
        // objectWillChange comes before the change: read it on the next turn.
        watch = calls?.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refresh() }
    }

    /// The chat's word: whether the contact takes calls at all, and whether one can be placed now.
    func update(shown: Bool, ready: Bool) {
        if isShown != shown { isShown = shown }
        isReady = ready
        refresh()
    }

    func ring(video: Bool) {
        guard canStart else { return }
        start(video)
    }

    private func refresh() {
        let can = isShown && isReady && !isBusy()
        if canStart != can { canStart = can }
    }
}
