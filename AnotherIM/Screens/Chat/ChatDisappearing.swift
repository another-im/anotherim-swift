import SwiftUI

/// One chat's disappearing-messages timer (XEP-0466, libtacky's `ephemeral`;
/// anotherim-js `state/ephemeral.ts`, per chat rather than per store):
/// asked when the chat opens and on every reconnect, then kept by
/// `<TimerChanged>`. A libtacky without the module answers "not implemented"
/// and nothing of it is shown.
///
/// A timer picked here is drawn at once and put back on a refusal, said
/// through `onError`.
@MainActor
final class ChatDisappearing: ObservableObject {
    /// Seconds; 0 when off or not known yet.
    @Published private(set) var seconds = 0
    /// libtacky has answered: the timer can be shown and set.
    @Published private(set) var isSupported = false
    /// A contact through a Telegram gateway, which takes Telegram's timers only.
    @Published private(set) var isTelegram = false
    var onError: @MainActor (String) -> Void = { _ in }

    let owner: BareJID
    /// The chat as `ephemeral` takes it: a contact's bare JID, a room's `room@service?join`, a PM whole.
    let chat: String

    private let api: @MainActor () -> TackyAPI?
    private var eventsTask: Task<Void, Never>?
    private var stops = 0
    /// Moved by every write (ours, a `<TimerChanged>`): a read that went out before it says what was there before.
    private var generation: UInt64 = 0

    init(owner: BareJID, chat: String, api: @escaping @MainActor () -> TackyAPI?) {
        self.owner = owner
        self.chat = chat
        self.api = api
    }

    deinit {
        eventsTask?.cancel()
    }

    func start(runtime: XMPPRuntime) async {
        guard eventsTask == nil else { return }
        let owner = owner
        let chat = chat
        let stopped = stops
        let events = await runtime.events { ChatDisappearing.wants($0, owner: owner, chat: chat) }
        let task = Task { [weak self] in
            for await event in events {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
        guard stopped == stops, eventsTask == nil else {
            task.cancel()
            return
        }
        eventsTask = task
        await read()
        if !chat.hasSuffix("?join"), !chat.contains("/") {
            isTelegram = await GatewayDomains.shared.network(of: chat, acc: owner.rawValue, api: runtime.api) == .telegram
        }
    }

    func stop() {
        stops += 1
        eventsTask?.cancel()
        eventsTask = nil
    }

    nonisolated static func wants(_ event: XMPPEvent, owner: BareJID, chat: String) -> Bool {
        guard event.account == owner else { return false }
        switch event.kind {
        case .connectionState:
            return true

        case .ephemeralTimerChanged(let jid, _):
            return RoomAddress.sameChat(jid, chat)

        default:
            return false
        }
    }

    func handle(_ event: XMPPEvent) async {
        switch event.kind {
        case .ephemeralTimerChanged(_, let seconds):
            generation &+= 1
            isSupported = true
            self.seconds = seconds

        case .connectionState(let state):
            guard case .ready = state else { return }
            await read()

        default:
            break
        }
    }

    func read() async {
        guard let api = api() else { return }
        let asked = generation
        do {
            let value = try await api.ephemeralTimer(owner.rawValue, jid: chat)
            isSupported = true
            guard asked == generation else { return }
            seconds = max(0, value)
        } catch {
            let why = (error as? TackyError)?.backendMessage ?? XMPPError.from(error).message
            if why.range(of: "not implemented", options: .caseInsensitive) != nil { isSupported = false }
        }
    }

    /// The timer for both sides; 0 turns it off.
    func set(_ value: Int) async {
        guard value != seconds, let api = api() else { return }
        let was = seconds
        generation &+= 1
        seconds = value
        do {
            try await api.ephemeralSetTimer(owner.rawValue, jid: chat, seconds: value)
        } catch {
            seconds = was
            let why = (error as? TackyError)?.backendMessage ?? XMPPError.from(error).message
            onError(String(localized: "Chat.disappearing.refused", defaultValue: "Could not set the timer: \(why)"))
        }
    }

    /// The timers offered, in seconds; 0 is off.
    var choices: [Int] {
        isTelegram ? DisappearingWords.telegramChoices : DisappearingWords.choices
    }
}

/// A timer in words (anotherim-js `ephemeralLabel`, `ttlShort`, `ttlLeft`).
enum DisappearingWords {
    /// A disappearing message's mark as VoiceOver says it, with the time left once its count started
    /// (`left` in seconds, nil before).
    static func mark(ttl: Int, left: TimeInterval?) -> String {
        let title = ttl > 0
            ? String(localized: "Chat.disappearing.mark", defaultValue: "Disappearing messages: \(label(ttl))")
            : String(localized: "Chat.disappearing.message", defaultValue: "Disappearing message")
        guard let left else { return title }
        let time = Duration.seconds(Int(left.rounded(.up))).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        return "\(title), \(time)"
    }

    static let choices = [0, 300, 3600, 28_800, 86_400, 604_800, 2_419_200]
    /// Telegram's month, as its auto-delete counts one (31 days).
    static let telegramMonth = 2_678_400
    /// What Telegram's auto-delete has, through its gateway.
    static let telegramChoices = [0, 86_400, 604_800, telegramMonth]

    /// "Off", "5 minutes", "8 hours", "4 weeks"; Telegram's month "1 month".
    static func label(_ seconds: Int) -> String {
        if seconds <= 0 { return String(localized: "Chat.disappearing.off", defaultValue: "Off") }
        if seconds == telegramMonth { return String(localized: "Chat.disappearing.month", defaultValue: "1 month") }
        let (count, unit) = split(seconds)
        return Duration.seconds(count * unit.seconds).formatted(.units(allowed: [unit.unit], width: .wide))
    }

    /// The timer in a few characters: "5m", "1h", "1d", "1w"; Telegram's month "31d".
    static func short(_ seconds: Int) -> String {
        guard seconds > 0 else { return "" }
        let (count, unit) = split(seconds)
        return Duration.seconds(count * unit.seconds).formatted(.units(allowed: [unit.unit], width: .narrow))
    }

    private struct Unit {
        let seconds: Int
        let unit: Duration.UnitsFormatStyle.Unit
    }

    private static func split(_ seconds: Int) -> (Int, Unit) {
        let units = [
            Unit(seconds: 604_800, unit: .weeks), Unit(seconds: 86_400, unit: .days),
            Unit(seconds: 3600, unit: .hours), Unit(seconds: 60, unit: .minutes)
        ]
        for unit in units where seconds % unit.seconds == 0 {
            return (seconds / unit.seconds, unit)
        }
        return (seconds, Unit(seconds: 1, unit: .seconds))
    }
}

/// A disappearing message's mark beside its time (anotherim-js `ttlPie`): a
/// ring with a pie inside, whole until the count starts, then emptying as
/// the time runs out; the words are for VoiceOver.
struct ChatTimerPie: View {
    let ttl: Int
    /// Microseconds; 0 while the count has not started.
    let expiresAt: Int64
    let color: Color

    var body: some View {
        if expiresAt > 0 {
            TimelineView(.periodic(from: .now, by: step)) { context in
                pie(left: left(at: context.date))
            }
        } else {
            pie(left: nil)
        }
    }

    /// About fifty steps over the message's life, a second apart at the least, a minute at the most.
    private var step: TimeInterval {
        let whole = TimeInterval(ttl > 0 ? ttl : 60)
        return min(60, max(1, (whole / 48).rounded()))
    }

    private func left(at date: Date) -> TimeInterval {
        max(0, TimeInterval(expiresAt) / 1_000_000 - date.timeIntervalSince1970)
    }

    private func pie(left: TimeInterval?) -> some View {
        let fraction = left.map { ttl > 0 ? min(1, $0 / TimeInterval(ttl)) : 1 } ?? 1
        return ZStack {
            Circle()
                .stroke(color, lineWidth: 1.5)
            PieSlice(fraction: fraction)
                .fill(color)
                .padding(2.4)
        }
        .frame(width: 11, height: 11)
        .accessibilityElement()
        .accessibilityLabel(words(left: left))
    }

    private func words(left: TimeInterval?) -> String {
        let title = ttl > 0
            ? String(localized: "Chat.disappearing.mark", defaultValue: "Disappearing messages: \(DisappearingWords.label(ttl))")
            : String(localized: "Chat.disappearing.message", defaultValue: "Disappearing message")
        guard let left else { return title }
        let time = Duration.seconds(Int(left.rounded(.up))).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .abbreviated, maximumUnitCount: 2))
        return "\(title), \(time)"
    }
}

private struct PieSlice: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard fraction > 0.001 else { return path }
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2
        guard fraction < 0.999 else { return Path(ellipseIn: rect) }
        path.move(to: centre)
        path.addArc(
            center: centre, radius: radius,
            startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * fraction), clockwise: false
        )
        path.closeSubpath()
        return path
    }
}
