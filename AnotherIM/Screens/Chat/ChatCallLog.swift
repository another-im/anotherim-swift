import Combine
import SwiftUI
import UIKit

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
