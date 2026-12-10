import SwiftUI

/// A disappearing message's mark beside its time (style guide 4в23): a ring with a pie inside, whole until the
/// count starts, then emptying as the time runs out, in the time's colour; the words are for VoiceOver.
struct ChatTimerPie: View {
    let ttl: Int
    /// microseconds; 0 while the count has not started
    let expiresAt: Int64
    let color: Color

    @ScaledMetric(relativeTo: .caption2) private var side: CGFloat = 11

    var body: some View {
        if expiresAt > 0 {
            TimelineView(.periodic(from: .now, by: step)) { context in
                pie(left: max(0, dateFromMicroseconds(expiresAt).timeIntervalSince(context.date)))
            }
        } else {
            pie(left: nil)
        }
    }

    /// about fifty steps over the message's life, a second apart at the least, a minute at the most
    private var step: TimeInterval {
        min(60, max(1, (TimeInterval(ttl > 0 ? ttl : 60) / 48).rounded()))
    }

    private func pie(left: TimeInterval?) -> some View {
        let fraction = left.map { ttl > 0 ? min(1, $0 / TimeInterval(ttl)) : 1 } ?? 1
        return ZStack {
            Circle()
                .stroke(color, lineWidth: 1.5)
            ChatPieSlice(fraction: fraction)
                .fill(color)
                .padding(side * 0.22)
        }
        .frame(width: side, height: side)
        .accessibilityElement()
        .accessibilityLabel(DisappearingWords.mark(ttl: ttl, left: left))
    }
}

private struct ChatPieSlice: Shape {
    let fraction: Double

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard fraction > 0.001 else { return path }
        guard fraction < 0.999 else { return Path(ellipseIn: rect) }
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        path.move(to: centre)
        path.addArc(
            center: centre,
            radius: min(rect.width, rect.height) / 2,
            startAngle: .degrees(-90),
            endAngle: .degrees(-90 + 360 * fraction),
            clockwise: false
        )
        path.closeSubpath()
        return path
    }
}

/// The header's mark while a timer runs: the glyph and its length ("1d"), before the status line.
struct ChatHeaderTimerMark: View {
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

/// The header menu's timer, the one in force ticked: a contact's, or a room's we moderate (style guide 4в23).
enum ChatDisappearingMenu {
    @MainActor
    static func entry(disappearing: ChatDisappearing, isRoom: Bool, keepsHistory: Bool) -> KitMenuEntry {
        let note = note(isRoom: isRoom, keepsHistory: keepsHistory)
        let choices: [KitMenuEntry] = disappearing.choices.map { seconds in
            .item(KitMenuItem(id: "disappearing.\(seconds)", title: DisappearingWords.label(seconds), isChecked: seconds == disappearing.seconds) {
                Task { await disappearing.set(seconds) }
            })
        }
        return .item(KitMenuItem(
            id: "disappearing",
            title: String(localized: "Chat.disappearing.title", defaultValue: "Disappearing Messages"),
            subtitle: DisappearingWords.label(disappearing.seconds),
            systemImage: "timer",
            children: [.note("disappearing", note), .separator("disappearing.note")] + choices
        ))
    }

    private static func note(isRoom: Bool, keepsHistory: Bool) -> String {
        if keepsHistory {
            return String(localized: "Chat.disappearing.note.kept", defaultValue: "Messages vanish this long after sending. A copy stays here.")
        }
        return isRoom
            ? String(localized: "Chat.disappearing.note.room", defaultValue: "Messages vanish for every member this long after sending.")
            : String(localized: "Chat.disappearing.note", defaultValue: "Messages vanish on both sides this long after sending.")
    }
}
