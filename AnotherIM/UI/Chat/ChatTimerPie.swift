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
