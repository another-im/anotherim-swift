import AnotherDesign
import AnotherFormat
import SwiftUI

/// Unread count, a mention, or a dot for a chat marked unread; dimmed when
/// muted (the accent is grey in the dark theme, so grey alone would not show it).
public struct UnreadBadge: View {
    let unread: Int
    let mention: Bool
    let markedUnread: Bool
    let muted: Bool

    public init(count: Int, mention: Bool = false, markedUnread: Bool = false, muted: Bool = false) {
        (self.unread, self.mention, self.markedUnread, self.muted) = (count, mention, markedUnread, muted)
    }

    public var body: some View {
        HStack(spacing: Space.tight) {
            if mention { badge(Text(verbatim: "@")) }
            if unread > 0 {
                badge(Text(verbatim: badgeText(unread)))
            } else if markedUnread && !mention {
                Circle().fill(fill).frame(width: 10, height: 10)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(mention ? Text("Mentioned, \(unread) unread") : Text("\(unread) unread"))
    }

    private var fill: AnyShapeStyle { muted ? AnyShapeStyle(.fill) : AnyShapeStyle(.accent) }

    private func badge(_ text: Text) -> some View {
        text.font(.badge).monospacedDigit()
            .foregroundStyle(muted ? AnyShapeStyle(.secondary) : AnyShapeStyle(.onAccent))
            .padding(.horizontal, 6)
            .frame(minWidth: 20, minHeight: 20)
            .background(fill, in: .capsule)
    }
}

/// Where an outgoing message is: a spinner, one tick, two, two in full
/// strength once read (the accent is grey in the dark theme, too close to
/// the dimmed ticks), a red mark when it failed. Takes the bubble's text colour.
public struct DeliveryTicks: View {
    let delivery: Delivery

    public init(_ delivery: Delivery) {
        self.delivery = delivery
    }

    public var body: some View {
        Group {
            switch delivery {
            case .sending: ProgressView().controlSize(.mini)
            case .sent: ticks(1).foregroundStyle(.secondary)
            case .delivered: ticks(2).foregroundStyle(.secondary)
            case .read: ticks(2).foregroundStyle(.primary)
            case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.negative)
            }
        }
        .font(.messageMeta)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }

    private func ticks(_ count: Int) -> some View {
        HStack(spacing: -4) {
            ForEach(0..<count, id: \.self) { _ in Image(systemName: "checkmark") }
        }
    }

    private var label: Text {
        switch delivery {
        case .sending: Text("Sending")
        case .sent: Text("Sent")
        case .delivered: Text("Delivered")
        case .read: Text("Read")
        case .failed: Text("Not sent")
        }
    }
}

/// Someone is typing.
public struct TypingDots: View {
    public init() {}

    public var body: some View {
        Image(systemName: "ellipsis")
            .symbolEffect(.variableColor.iterative.dimInactiveLayers, options: .repeating)
            .accessibilityLabel(Text("Typing"))
    }
}
